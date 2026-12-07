## 문제 (Windows 실사용 사고, 2026-12-07 · 데몬 0.15.x)

부서 4개(본부·설교부·논문부·투자부)로 운영 중:

1. **설교부 데몬(`\\.\pipe\cys-dept-dept-3`)이 실행 중 사라짐** → 그 부서 master pane에 입력할 때마다
   `입력 전송 실패 — cannot connect to cysd pipe: 지정된 파일을 찾을 수 없습니다. (os error 2)`.
   pane `×` 닫기도 안 됨. 본부 `\\.\pipe\cys`·`cys-dept-dept-4`는 살아 있었음(`Get-ChildItem \\.\pipe\` 실측).
   죽은 부서는 **앱 시작 시 복원**에서만 다시 켜지므로, 앱 재시작 전까지 계속 실패.
2. **pane 안 `cys` 명령이 형제 cysd를 호출자 cwd에서 자동 기동** — master pane이 "본부 연결 확인 명령이
   데몬을 저절로 켜 버렸고 40초 응답 없음"이라고 자기 보고했고, 그 pane 라벨이 `· win11`(C:\Users\win11)이 됨.
   관리자 PowerShell에서 복구 명령을 친 뒤에는 모든 pane 라벨이 `· system32`가 되고, 워커가
   `C:/Users/win11/_round/SESSION_STATE.md` 같은 엉뚱한 경로를 찾음.
3. **작업 중 노드에 각성 핑 누적** — reviewer-gemini pane에 "지침 각성 확인 핑"이 7회 이상 쌓이고
   worker pane에 `Queued` 표시. 재시작마다 phoenix가 노드당 `reinject --check`를 2회(stage_reinject·g2_ack)
   보내는데, 바쁜 노드는 4~6초 안에 ACK를 못 해 디렉티브 전문까지 재주입됨.

## 변경 (3파일, 커밋 3개)

**1) `src/bin/cys.rs` — 자동 기동 정리**
- `connect()`: 소켓이 부서 소켓(`cys::is_dept_socket`)이면 형제 cysd 자동 기동을 하지 않고, `cys-dept launch` / 앱 재시작 안내 오류를 반환합니다. 부서 데몬의 단일 진입점(`cys-dept launch`: 레지스트리·ACL·pack_dir·로그)을 우회하는 '유령 부서 데몬'을 막습니다(#64 의 "autostart 가 묘비·레지스트리를 보지 않음"과 같은 근원, #43 은 cys-dept 내부 2곳만 가드).
- `spawn_detached_daemon()`: `current_dir`을 cysd 실행 파일 폴더로 고정합니다.

**2) `src-tauri/src/main.rs` + `ui/src/main.ts` — 실행 중 부서 자동 복구**
- `ensure_daemon()`: 같은 기준으로 `current_dir` 고정.
- `send_input`/`send_key`가 부서 소켓에서 "데몬 부재"(os error 2/61/111, `cannot connect to cysd` 접두) 오류를 받으면 `revive_dept_on_dead_socket()`이 백그라운드로 `launch_dept_daemon()`(= `cys-dept launch`)을 호출합니다.
  - 레지스트리(`depts.json`) 등록 부서만, 묘비(`dept_tombstones`) 부서는 제외 — 시작 시 복원과 같은 게이트.
  - 부서당 60초 쿨다운(입력 연타 폭주 방지). 231(busy)·타임아웃은 대상 아님.
  - 원래 입력은 재전송하지 않습니다(재기동 후 surface id가 바뀜).
- UI: `dept-revived` 이벤트(start/done/error) 토스트. done이면 `socketForSlug` 갱신, 칸 재연결이 안 되면 ↻ 재시작 안내.
  화면 pane을 새 surface에 자동으로 다시 붙이는 것은 하지 않았습니다(#63 과 같은 GUI 재부착 영역이라 별도 논의가 필요해 보임).

**3) `src/bin/cys.rs` — `reinject --check` busy 게이트**
- `reinject_check_should_defer_busy()`(순수 함수): `idle_secs < 15` 또는 `queue_depth > 0`이면 작업 중으로 판정.
- 작업 중이면 최대 `max(timeout, 20)`초 동안 2초 간격으로 다시 확인하고, 그래도 바쁘면 핑·전문 재주입을 모두 보류합니다(`busy — ping deferred`, rc=0). 출력에 '각성'/'awake'를 넣지 않아 phoenix g2_ack는 ACK로 오인하지 않고 unverified로 진행합니다.
- 필드가 없는 구 데몬 응답은 기존 동작 그대로입니다. 단위 테스트를 추가했습니다.

**4) `src/bin/cys.rs` — 작업 스케줄러 태스크 `WorkingDirectory` 지정 (2번째 커밋)**
- `cysd_task_xml()`의 `<Exec>`에 `<WorkingDirectory>`(cysd 실행 파일 폴더)를 추가했습니다. 지금은 비어 있어 Windows가 기본값 `%windir%\System32`로 cysd를 띄웁니다. 그래서 로그온 기동이나 RestartOnFailure 재기동 뒤 모든 pane이 `PS C:\Windows\system32> claude …`로 시작했습니다. cysd를 `Stop-Process -Force`로 정리한 뒤 실제로 이렇게 재현됐습니다(데몬 pid 유지, pane 라벨 `· system32`).

**5) `src/bin/cys.rs` — System32로 오염된 노드 cwd를 home으로 교정 (3번째 커밋)**
- `sanitize_launch_cwd()`가 루트(`/`, `C:\`)뿐 아니라 `X:\Windows`와 그 하위(System32, SysWOW64)도 home으로 바꿉니다(`is_windows_system_dir()`, 진리표 테스트 확장).
- 데몬을 올바른 폴더에서 다시 켜도 topology `saved`와 phoenix roster에 영속된 `cwd=C:\Windows\system32`가 restore로 그대로 쓰여, master, worker, cso가 계속 `PS C:\Windows\system32> claude`로 태어나는 것을 실제로 확인했습니다(데몬 pid 교체 후 재현).

## 검증

| 항목 | 결과 |
|---|---|
| `cargo test --bin cys` | 68 passed (신규 `reinject_check_defers_when_agent_busy` 포함) |
| `cargo test --bin cysd` | 397 passed / 1 failed — `ready_prefers_bundled_python_absolute_path`는 **변경 전 main(94f6d97)에서도 동일하게 실패**(Linux 환경 문제로 보임, 이 PR 무관) |
| `cargo check --bin cys --bin cysd --target x86_64-pc-windows-gnu` | 통과 (2번째 커밋 포함) |
| `cargo check -p cys-app --target x86_64-pc-windows-gnu` | 통과 (sidecar·resources는 빈 자리표시 파일로 대체) |
| `bun build ui/src/main.ts` · `tsc --noEmit`(변경 구간) | 통과 |
| `scripts/secret-scan.sh --all` | clean |
| **실제 Windows 실행 검증** | **미실시** — 위 사고 재현·수정 확인은 Windows 실기에서 부탁드립니다 |

## 검토가 필요한 점

- **1)의 부서 autostart 전면 차단**: `formation-heartbeat` ensure 트리처럼 CLI autostart로 부서를 되살리던 경로가 있다면 그 경로도 멈춥니다(#64 는 오히려 그 부활을 버그로 보고). 의도된 경로라면 "레지스트리 등록·비묘비 부서만 `cys-dept launch` 위임"으로 바꿀 수 있습니다.
- #41 B(launch가 "가동 완료"라고 하지만 파이프 미바인드)가 재현되면 2)는 `dept-revived` error 토스트로 끝납니다.
- 메모리 부족(`memory allocation of 67108864 bytes failed` — Codex pane)도 같은 시간대에 관측돼, 부서 데몬 사망의 근본 계기는 메모리 압박일 가능성이 있습니다. 이 PR은 사망 후 복구만 다룹니다.

## 작성 환경 공개

이 변경은 **AI 에이전트가 작성**했고, 사용자(이 계정 주인)가 사고 화면을 제공하고 PR 제출을 승인했습니다.
- 모델: Claude Opus 5.5 · 하네스: Claude Code (claude.ai 클라우드 세션) · 사용자 PC 접근 없음(스크린샷과 사용자가 실행한 PowerShell 결과만 사용)
- 큰 변경 전 이슈 먼저 열기 규칙(CONTRIBUTING)을 확인했습니다. 방향이 맞지 않으면 이슈로 옮기거나 일부만 분리하겠습니다.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01TUzHomXpbDZtJmJYMQXgqr
