$ErrorActionPreference = 'Continue'
function Say([string]$m, [string]$c = 'White') { Write-Host $m -ForegroundColor $c }
function CysdProcs { Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'cysd*' } }

Say ''
Say '=== CYSJavis 자동 정리를 시작합니다 ===' Cyan
Say ''

# 0) 관리자 권한이면 중지 (관리자 권한으로 켜면 폴더·권한이 또 꼬입니다)
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if ((New-Object Security.Principal.WindowsPrincipal $me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Say '[중지] 관리자 권한으로 실행됐어요.' Yellow
    Say '이 창을 닫고, 파일을 마우스 왼쪽 버튼으로 그냥 두 번 클릭해 주세요.' Yellow
    return
}

# 1) 설치 폴더 찾기 (cys-app.exe · cysd.exe 가 함께 있는 폴더)
$dir = $null
$p = Get-Process -Name 'cys-app', 'cysd' -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1
if ($p) { $dir = Split-Path $p.Path }
if (-not $dir -or -not (Test-Path (Join-Path $dir 'cys-app.exe'))) {
    $c = Join-Path $env:LOCALAPPDATA 'cys'
    if (Test-Path (Join-Path $c 'cys-app.exe')) { $dir = $c }
}
if (-not $dir -or -not (Test-Path (Join-Path $dir 'cys-app.exe'))) {
    $f = Get-ChildItem -Path $env:LOCALAPPDATA, $env:ProgramFiles -Filter 'cys-app.exe' -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($f) { $dir = $f.DirectoryName }
}
if (-not $dir -or -not (Test-Path (Join-Path $dir 'cysd.exe'))) {
    Say '[중지] CYSJavis 설치 폴더를 찾지 못했어요. 이 창을 캡처해서 보내 주세요.' Red
    return
}
$cysd = Join-Path $dir 'cysd.exe'
$app = Join-Path $dir 'cys-app.exe'
Say "1/6 설치 폴더 확인: $dir" Green

# 2) 자동 재시작 예약(작업 스케줄러 'cysd')에 올바른 작업 폴더 지정
$task = Get-ScheduledTask -TaskName 'cysd' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($task) {
    $act = $task.Actions | Select-Object -First 1
    if ($act.WorkingDirectory -ne $dir) {
        $act.WorkingDirectory = $dir
        try {
            Set-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Action $task.Actions -ErrorAction Stop | Out-Null
            Say '2/6 자동 재시작 예약에 올바른 폴더를 지정했어요.' Green
        } catch {
            Say ('2/6 [참고] 자동 재시작 예약은 고치지 못했어요: ' + $_.Exception.Message) Yellow
        }
    } else {
        Say '2/6 자동 재시작 예약은 이미 올바른 폴더예요.' Green
    }
} else {
    Say '2/6 자동 재시작 예약은 없어요. 그대로 진행해요.' Green
}

# 3) 앱과 관리 프로그램(본부·부서 모두) 끄기 — 딸린 프로그램까지 통째로(트리) 끕니다.
#    관리 프로그램만 끄면 그 아래에서 돌던 직원(claude·codex·gemini)이 고아로 남아, 그들이 부르는
#    `cys` 명령이 관리 프로그램을 곧바로 다시 켜 버립니다. 그래서 직원과 `cys` 명령도 함께 정리합니다.
function KillTreeByName([string]$exe) { & taskkill.exe /F /T /IM $exe 2>$null | Out-Null }
function KillOrphanAgents {
    $all = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue
    $alive = @{}
    foreach ($q in $all) { $alive[[int]$q.ProcessId] = $true }
    $names = @('claude.exe', 'codex.exe', 'gemini.exe', 'node.exe', 'bash.exe', 'python.exe', 'python3.exe')
    foreach ($q in $all) {
        if ($names -contains $q.Name.ToLower() -and -not $alive.ContainsKey([int]$q.ParentProcessId) -and
            ("$($q.CommandLine)" -match '(?i)claude|codex|gemini|cys|javis')) {
            Stop-Process -Id $q.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}
KillTreeByName 'cys-app.exe'
Start-Sleep -Seconds 1
for ($i = 0; $i -lt 6 -and (CysdProcs); $i++) {
    foreach ($q in @(CysdProcs)) { & taskkill.exe /F /T /PID $q.Id 2>$null | Out-Null }
    KillTreeByName 'cys.exe'
    KillOrphanAgents
    Start-Sleep -Seconds 2
}
if (CysdProcs) {
    Say '3/6 [중지] 관리 프로그램이 꺼지지 않아요. 아래 목록을 캡처해서 보내 주세요.' Red
    Get-CimInstance Win32_Process -Filter "Name like 'cysd%'" | ForEach-Object {
        $par = Get-CimInstance Win32_Process -Filter "ProcessId=$($_.ParentProcessId)" -ErrorAction SilentlyContinue
        Say ("    cysd 번호 {0} / 부모: {1} ({2})" -f $_.ProcessId, $par.Name, $_.ParentProcessId) Yellow
    }
    return
}
Say '3/6 앱과 관리 프로그램, 딸린 직원들을 모두 껐어요.' Green

# 3-2) 저장된 기록 속 'System32 작업 폴더'를 내 폴더(홈)로 바꾸기 (원본은 .bak-cysrepair 로 백업)
$homeEsc = $HOME.Replace('\', '\\')
$pat = '(?i)("cwd"\s*:\s*")[a-z]:(?:\\\\|/)windows(?:(?:\\\\|/)[^"]*)?(")'
$roots = @((Join-Path $env:LOCALAPPDATA 'cys'), (Join-Path $HOME '.cys')) | Where-Object { Test-Path $_ }
$fixed = 0
foreach ($r in $roots) {
    Get-ChildItem -Path $r -Recurse -File -Include 'topology.json', 'desired_roster.json' -ErrorAction SilentlyContinue | ForEach-Object {
        $f = $_.FullName
        try {
            $t = [System.IO.File]::ReadAllText($f)
            $n = [regex]::Replace($t, $pat, ('${1}' + $homeEsc + '${2}'))
            if ($n -ne $t) {
                Copy-Item -LiteralPath $f -Destination ($f + '.bak-cysrepair') -Force
                [System.IO.File]::WriteAllText($f, $n, (New-Object System.Text.UTF8Encoding $false))
                $fixed++
            }
        } catch {
            Say ('    [참고] 고치지 못한 파일: ' + $f) Yellow
        }
    }
}
Say "4/6 저장된 기록 속 System32 폴더를 고쳤어요 (파일 $fixed 개)." Green

# 4) 관리 프로그램을 설치 폴더에서 켜기
Start-Process -FilePath $cysd -WorkingDirectory $dir -WindowStyle Hidden
$ok = $false
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    if ([System.IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\cys') { $ok = $true; break }
}
if (-not $ok) {
    Say '5/6 [주의] 관리 프로그램이 20초 안에 준비되지 않았어요. 앱이 다시 켜 줄 거예요.' Yellow
} else {
    $np = (CysdProcs | Select-Object -First 1).Id
    Say "5/6 관리 프로그램을 올바른 폴더에서 켰어요 (새 번호: $np)." Green
}

# 5) 앱 켜기 (부서·칸은 앱이 자동으로 되살립니다)
Start-Process -FilePath $app -WorkingDirectory $dir
Say '6/6 CYSJavis 앱을 켰어요.' Green
Say ''
Say '=== 끝났어요! ===' Cyan
Say '1~2분 기다리면 부서와 칸들이 자동으로 돌아와요.'
Say '칸 이름 뒤가 "· cys" 로 보이면 정상이에요. 이 창은 닫으셔도 돼요.'
