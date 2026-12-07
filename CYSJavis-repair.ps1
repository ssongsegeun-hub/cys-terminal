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
Say "1/5 설치 폴더 확인: $dir" Green

# 2) 자동 재시작 예약(작업 스케줄러 'cysd')에 올바른 작업 폴더 지정
$task = Get-ScheduledTask -TaskName 'cysd' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($task) {
    $act = $task.Actions | Select-Object -First 1
    if ($act.WorkingDirectory -ne $dir) {
        $act.WorkingDirectory = $dir
        try {
            Set-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -Action $task.Actions -ErrorAction Stop | Out-Null
            Say '2/5 자동 재시작 예약에 올바른 폴더를 지정했어요.' Green
        } catch {
            Say ('2/5 [참고] 자동 재시작 예약은 고치지 못했어요: ' + $_.Exception.Message) Yellow
        }
    } else {
        Say '2/5 자동 재시작 예약은 이미 올바른 폴더예요.' Green
    }
} else {
    Say '2/5 자동 재시작 예약은 없어요. 그대로 진행해요.' Green
}

# 3) 앱과 관리 프로그램(본부·부서 모두) 끄기
Get-Process -Name 'cys-app' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
for ($i = 0; $i -lt 5 -and (CysdProcs); $i++) {
    CysdProcs | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}
if (CysdProcs) {
    Say '3/5 [중지] 관리 프로그램이 꺼지지 않아요. 컴퓨터를 다시 시작한 뒤 이 파일을 다시 실행해 주세요.' Red
    return
}
Say '3/5 앱과 관리 프로그램을 모두 껐어요.' Green

# 4) 관리 프로그램을 설치 폴더에서 켜기
Start-Process -FilePath $cysd -WorkingDirectory $dir -WindowStyle Hidden
$ok = $false
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    if ([System.IO.Directory]::GetFiles('\\.\pipe\') -contains '\\.\pipe\cys') { $ok = $true; break }
}
if (-not $ok) {
    Say '4/5 [주의] 관리 프로그램이 20초 안에 준비되지 않았어요. 앱이 다시 켜 줄 거예요.' Yellow
} else {
    $np = (CysdProcs | Select-Object -First 1).Id
    Say "4/5 관리 프로그램을 올바른 폴더에서 켰어요 (새 번호: $np)." Green
}

# 5) 앱 켜기 (부서·칸은 앱이 자동으로 되살립니다)
Start-Process -FilePath $app -WorkingDirectory $dir
Say '5/5 CYSJavis 앱을 켰어요.' Green
Say ''
Say '=== 끝났어요! ===' Cyan
Say '1~2분 기다리면 부서와 칸들이 자동으로 돌아와요.'
Say '칸 이름 뒤가 "· cys" 로 보이면 정상이에요. 이 창은 닫으셔도 돼요.'
