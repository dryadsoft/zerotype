# ZeroType

개인용 **macOS 네이티브 AI 음성 받아쓰기(Typeless 클론)** 메뉴바 앱입니다.  
어느 앱에서든 단축키를 눌러 말하면 추임새 제거, 말 정정 반영, 자동 목록·문단 정리까지 마친 텍스트를 현재 커서 위치에 바로 입력해줍니다. 텍스트를 선택한 상태에서 말하면 **Speak-to-Edit** 모드로 전환되어 수정·번역·요약 후 선택 영역을 바로 덮어씁니다.

---

## 주요 기능

- **글로벌 단축키 (Hold / Toggle 지원)**: 기본 `오른쪽 Option (⌥)`, 그 외 `오른쪽 Command (⌘)`, `Fn`, `Option+Space`, `Control+Space` 선택 가능 (`Esc`로 녹음 취소)
- **플로팅 HUD 오버레이**: 포커스를 빼앗지 않는 하단 캡슐형 HUD로 실시간 파형·녹음 시간·AI 처리 상태·완료/오류 메시지 표시
- **Speak-to-Edit (선택 텍스트 음성 편집)**: 텍스트를 드래그한 상태에서 단축키를 누르면 자동으로 편집 모드로 진입(HUD 보라색 `편집` 배지). 말로 수정·번역·요약·톤 변경을 지시하면 선택 영역에 바로 덮어쓰기
- **현재 커서 자동 붙여넣기**: `Cmd+V` 자동 입력 + 기존 클립보드 자동 복원 (손쉬운 사용 미허용 시 클립보드 복사로 안전 대체)
- **3종 클라우드 AI 엔진 선택**:
  - **Gemini** (기본): `gemini-2.5-flash` 단일 호출로 STT + AI 다듬기/편집 처리
  - **OpenAI**: `gpt-4o-mini-transcribe` + `gpt-4o-mini`
  - **Groq**: `whisper-large-v3-turbo` + `llama-3.3-70b-versatile`
- **다중 제공자 자동 폴백 (Failover)**: 2개 이상의 제공자 API 키를 등록하면 기본 제공자에서 한도 초과(`429`), 서버 오류(`5xx`), 인증(`401`/`403`), 네트워크 오류가 발생할 때 다음 제공자로 자동 전환 (`AI 엔진` 탭에서 순서 조정 가능)
- **Typeless · Handy 스타일 6종 후처리 모드** (메뉴바에서 원클릭 전환 가능):
  - **정제 (Typeless)**: 문장 첫머리 `어/음`까지 추임새 완전 제거·말 정정(`말고`/`아니`) 반영·자연스러운 문장 정제 및 목록화
  - **요약**: 길게 말한 내용을 반복 없이 핵심 요점·불릿으로 압축 요약
  - **프롬프트**: AI 코딩/채팅 에이전트 지시용으로 목표·요구사항·제약조건 구조화
  - **정중**: 슬랙·이메일·보고서용 깔끔한 존댓말/비즈니스 문체로 정제
  - **최소 (Handy)**: 원문 표현 유지, 추임새·말 정정·구두점·음성 서식 명령(`줄바꿈`/`새 문단`)만 최소 교정
  - **원문**: AI 후처리 없이 STT 원문 그대로 입력
  - 메뉴바 `최근 결과` 카드에서 **원문 비교** 토글로 STT 원문과 정제 결과를 바로 대조 가능
- **메뉴바 팝오버 & 히스토리**: 최근 받아쓰기/편집 50건 자동 저장 및 원클릭 복사 (`편집` 항목 배지 구분)
- **외부 의존성 0개**: Swift 6 + SwiftUI/AppKit + Foundation 순수 네이티브 구현

---

## 설치 및 실행 방법

### 요구 사항

- **macOS 14.0 (Sonoma)** 이상
- **Swift 6** / Xcode Command Line Tools (`xcode-select --install`)
- 클라우드 AI API 키 1개 이상 (**Gemini**, **Groq**, **OpenAI** 중 선택)

### 1. 빌드 및 실행

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/ZeroType.app
```

`scripts/build-app.sh`는 다음을 한 번에 수행합니다:
1. `swift build -c release`로 릴리스 바이너리 컴파일
2. `dist/ZeroType.app` 번들 생성 (`Resources/Info.plist` 포함)
3. ad-hoc 코드 서명 (`codesign --force --deep --sign -`)
4. 서명 검증 (`codesign --verify --deep --strict`) 및 `plutil -lint`

### 2. `/Applications`에 영구 설치 (권장)

```bash
cp -R dist/ZeroType.app /Applications/
open /Applications/ZeroType.app
```

### 3. 로그인 시 자동 실행 설정

1. **시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램** 열기
2. `로그인 시 열기`에서 `+` 클릭 → `/Applications/ZeroType.app` 추가

> **참고 (재빌드/업데이트 시 유의사항)**  
> ad-hoc 서명은 재빌드할 때마다 서명 해시가 달라질 수 있습니다. 업데이트 후 단축키나 자동 붙여넣기가 동작하지 않으면 **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용**에서 기존 `ZeroType` 항목을 `-`로 제거한 뒤 새 앱을 다시 추가해주세요.

---

## 초기 설정 (3분 세팅)

첫 실행 시 사용 가능한 API 키가 없으면 설정 창이 자동으로 열립니다. 메뉴바의 파형 아이콘 → `설정...`에서도 언제든 열 수 있습니다.

### 1. API 키 발급 및 입력

`설정...` → **`AI 엔진`** 탭에서 원하는 제공자의 API 키를 입력하고 **저장** → **연결 테스트**를 눌러 확인합니다.

| 제공자 | 기본 모델 | 무료 티어 | 유료 예상 비용 (1분 발화 기준) | 키 발급 페이지 |
|---|---|---|---|---|
| **Gemini** (기본 추천) | `gemini-2.5-flash` | **있음 (0원)** | 약 $0.0026 (~3.6원/분) | [Google AI Studio](https://aistudio.google.com/apikey) |
| **Groq** | `whisper-large-v3-turbo` + `llama-3.3-70b-versatile` | **있음 (초고속)** | 종량제 매우 저렴 | [Groq Console](https://console.groq.com/keys) |
| **OpenAI** | `gpt-4o-mini-transcribe` + `gpt-4o-mini` | 없음 | 약 $0.0032 (~4.5원/분) | [OpenAI Platform](https://platform.openai.com/api-keys) |

> **비용 감 잡기**: 하루 10분(15초 × 40회, 월 5시간) 발화해도 유료 티어 기준 **월 1,100~1,400원** 수준입니다.  
> **데이터 학습 유의**: Gemini **무료 티어**는 입력 데이터가 제품 개선에 활용될 수 있습니다. 민감한 업무 내용은 **Gemini 유료 티어** 또는 **OpenAI** 사용을 권장합니다.

#### 자동 폴백 (Failover) 추천 구성
- 2개 이상의 API 키를 등록하고 **`AI 엔진 → 자동 폴백 (Failover)`**을 켜두세요.
- 추천 순서: **`1. Gemini → 2. Groq → 3. OpenAI`**
- 키가 없는 중간 제공자는 자동으로 건너뛰며, `순서 바꾸기` 버튼으로 2·3순위를 즉시 바꿀 수 있습니다.
- `429`(한도 초과), `5xx`(서버 오류), `401`/`403`, 네트워크 오류 시 자동으로 다음 제공자로 전환합니다. (`emptySpeech` 무음이나 짧은 오입력은 재시도하지 않습니다.)

### 2. 필수 권한 허용

`설정...` → **`권한`** 탭에서 두 권한을 모두 허용하고 **상태 새로고침**으로 초록색 `허용됨` 상태를 확인합니다.

- **마이크 접근**: 음성 녹음
- **손쉬운 사용 (Accessibility)**: 글로벌 단축키 감지, 선택 텍스트 읽기(Speak-to-Edit), 현재 커서 자동 붙여넣기(`Cmd+V`)

---

## 기본 사용법

### 단축키

| 옵션 | 설명 |
|---|---|
| `오른쪽 Option (⌥)` (기본) | 한 손으로 빠르게 누르기 편하며 일반 타이핑과 충돌이 적음 |
| `오른쪽 Command (⌘)` | 오른쪽 ⌥ 대신 사용 가능 |
| `Fn / 지구본 (🌐)` | 노트북 내장 키보드에서 편리 |
| `Option + Space (⌥Space)` | 조합키 선호 시 |
| `Control + Space (⌃Space)` | 조합키 선호 시 |
| `Esc` | 녹음 중 즉시 취소 |

- **Hold (누르고 말하기, 기본)**: 단축키를 누른 채 말하고 손을 떼면 입력 (누른 채 다른 키를 누르면 일반 macOS 단축키로 간주해 자동 취소)
- **Toggle (눌러서 시작/종료)**: 한 번 누르면 녹음 시작, 다시 누르면 종료 및 입력

### 일반 받아쓰기 예시

아무 입력창에 커서를 두고 말하면 됩니다.

- **말한 내용**: *"어... 음 내일 회의 3시 아니 4시에 시작하고, 그니까 준비할 거는 첫째로 디자인 시안 리뷰랑 둘째로 API 명세 확인입니다."*
- **자동 입력**:
  ```text
  내일 회의는 4시에 시작하며, 준비할 사항은 다음과 같습니다.
  1. 디자인 시안 리뷰
  2. API 명세 확인
  ```

### Speak-to-Edit (선택 텍스트 음성 편집)

이미 적힌 텍스트를 **드래그(선택)**한 상태에서 단축키를 누르면 자동으로 편집 모드로 전환됩니다 (`일반` 탭에서 ON/OFF 가능, 기본 ON).

| 상황 | 선택 후 말할 지시 예시 |
|---|---|
| **말투/톤 변환** | *"클라이언트한테 보낼 정중한 메일 톤으로 바꿔줘"* |
| **즉석 번역** | *"자연스러운 영어 PR 코멘트로 번역해줘"* |
| **요약/압축** | *"핵심만 3줄 불릿으로 요약해줘"* |
| **방금 쓴 문장 수정** | *"시간은 오후 4시로 바꾸고 참석자에 민수 추가해줘"* |
| **문법·오타 교정** | *"영문 문법이랑 어색한 표현만 살짝 다듬어줘"* |

### 플로팅 HUD 상태 안내

| 표시 | 의미 |
|---|---|
| 빨간 점 + 파형 | 일반 받아쓰기 녹음 중 |
| 보라색 점 + **`편집`** 배지 + 파형 | Speak-to-Edit 편집 지시 녹음 중 |
| 스피너 (`음성 인식 중...` / `AI 다듬는 중...`) | STT 및 AI 문장 다듬기 처리 중 |
| 보라색 테두리 + `AI 편집 중...` | 선택 텍스트 편집 처리 중 |
| 주황색 테두리 + `Gemini → Groq 전환 중...` | 오류/한도 초과로 다음 제공자 자동 폴백 중 |
| 초록 체크 (또는 `[Groq] ...`) | 입력 완료 (폴백으로 성공한 경우 처리 제공자 표기) |
| 주황 클립보드 아이콘 | 손쉬운 사용 미허용 등으로 자동 붙여넣기 대신 복사 완료 |

---

## AI-First 사용 가이드

ZeroType은 **키보드 타이핑을 줄이고, 생각의 흐름 그대로 AI에게 풍부한 맥락을 전달**할 때 가장 큰 효율을 냅니다.

### 1. AI 코딩 에이전트(Claude Code / Cursor / Codex / Antigravity) 프롬프트 입력

타이핑으로 길게 설명하기 귀찮아서 짧은 프롬프트를 치는 대신, **말로 배경·목표·제약조건까지 15~30초 구술**하세요.

- **말한 내용**:
  *"어 지금 `TranscriptionClient` 쪽에 자동 폴백 넣고 싶은데, 그니까 기본은 Gemini 쓰고 만약 429나 5xx 뜨면 Groq랑 OpenAI 순서로 넘어가게 해줘. 음 그리고 빈 음성일 때는 재시도하면 안 되고 기존 설정 JSON도 깨지지 않게 하위 호환 맞춰줘. 끝나면 swift test랑 build-app.sh 돌려줘."*
- **ZeroType 출력 (그대로 에이전트에 입력)**:
  ```text
  TranscriptionClient에 다중 제공자 자동 폴백을 추가해줘.
  - 기본 제공자는 Gemini를 사용하고, 429나 5xx 오류 발생 시 Groq → OpenAI 순으로 자동 전환
  - 빈 음성(emptySpeech) 오류일 때는 재시도하지 않음
  - 기존 설정 JSON과 하위 호환 유지
  - 작업 완료 후 swift test와 build-app.sh 실행하여 검증
  ```

### 2. 개발·업무 실전 워크플로우

- **PR / 이슈 작성**: 코드 diff를 보며 한국어로 거칠게 요약 구술 → 텍스트 선택 → Speak-to-Edit으로 *"개발자용 간결한 영어 PR 설명으로 바꿔줘"*
- **슬랙 / 이메일 응대**: 급하게 적은 초안 선택 → *"상대방 기분 안 상하게 부드럽고 명확한 존댓말로 다듬어줘"*
- **회의 직후 정리**: 회의 끝나고 바로 30초 동안 기억나는 액션 아이템 구술 → 자동 번호/불릿 목록으로 메모장에 입력
- **IDE 리팩토링 지시**: 함수나 에러 로그 드래그 후 보라색 편집 배지가 뜨면 *"이 코드의 문제점만 유지하고 간결한 주석 문장으로 요약해줘"*

### 3. 개인 사전 & 추가 스타일 지시사항 추천 템플릿

`설정...` → **`다듬기 & 사전`** 탭에 아래처럼 등록해두면 인식률과 출력 품질이 크게 좋아집니다.

- **개인 사전 (쉼표 또는 줄바꿈 구분)**:
  ```text
  ZeroType, SwiftUI, AppKit, Xcode, Supabase
  React Native, Next.js, TypeScript, Kubernetes, Docker
  Claude Code, Codex, Gemini, Groq, OpenAI
  ```
- **추가 스타일 지시사항 예시**:
  ```text
  - 영문 기술 용어, 함수명, 파일명, CLI 명령어는 번역하지 말고 원문 그대로 유지해줘.
  - 불필요한 인사말이나 과도한 수식어는 빼고 간결하고 명확하게 다듬어줘.
  - 나열된 항목이 2개 이상이면 자동으로 불릿(-) 또는 번호 목록으로 정리해줘.
  ```

### 4. AI 에이전트용 프로젝트 구조 & 개발 치트시트

이 저장소를 AI 코딩 에이전트로 확장할 때 참고할 핵심 구조입니다.

```text
zerotype/
├── Package.swift                     # Swift 6 Package (외부 의존성 0개, macOS 14+)
├── Resources/Info.plist              # LSUIElement=true, 마이크 권한 설명
├── scripts/build-app.sh              # Release 빌드 → dist/ZeroType.app 패키징·ad-hoc 서명·검증
├── Sources/
│   ├── ZeroTypeCore/                 # UI 독립 순수 코어 라이브러리 (테스트 대상)
│   │   ├── Models/
│   │   │   ├── Settings.swift        # AppSettings, AIProvider, HotkeyOption, Failover 순서 로직
│   │   │   ├── DictationState.swift  # DictationPhase, DictationMode, DictationError
│   │   │   └── DictationEntry.swift  # 히스토리 모델 (dictation/edit 하위 호환 Codable)
│   │   ├── Prompts/
│   │   │   └── CleanupPromptBuilder.swift # 받아쓰기 다듬기 & Speak-to-Edit 프롬프트
│   │   ├── Services/
│   │   │   ├── TranscriptionClient.swift  # CloudDictationService + 자동 폴백 파이프라인
│   │   │   ├── GeminiClient.swift         # Gemini 단일 호출 오디오 STT/다듬기/편집
│   │   │   ├── OpenAIClient.swift         # OpenAI 2단계 STT + Chat Completions
│   │   │   ├── GroqClient.swift           # Groq 2단계 Whisper + Llama
│   │   │   └── MultipartFormData.swift    # RFC-7578 multipart 업로더
│   │   └── Storage/
│   │       ├── SecretStore.swift     # secrets.json (0600) + 환경변수 폴백
│   │       └── HistoryStore.swift    # 최근 50건 history.json 영속화
│   └── ZeroTypeApp/                  # macOS 메뉴바 실행 타겟
│       ├── ZeroTypeApp.swift         # @main MenuBarExtra 엔트리포인트
│       ├── AppController.swift       # 전체 오케스트레이션 (녹음→캡처→AI→히스토리→주입)
│       ├── Audio/AudioRecorder.swift # 16kHz mono PCM WAV 녹음 + 레벨 미터링
│       ├── System/
│       │   ├── GlobalHotkeyManager.swift # Hold/Toggle 글로벌 단축키 + 합성 이벤트 무시
│       │   ├── TextInjector.swift        # AX 선택 텍스트 캡처 + Cmd+V 주입/클립보드 복원
│       │   └── PermissionManager.swift   # 마이크/손쉬운 사용 권한 체크·요청·설정 이동
│       └── UI/
│           ├── FloatingHUDView.swift / FloatingHUDController.swift
│           ├── MenuBarPopoverView.swift
│           └── SettingsView.swift / SettingsWindowController.swift
└── Tests/ZeroTypeCoreTests/          # 프롬프트, Multipart, 3종 AI, Failover, 저장소 유닛 테스트
```

자주 쓰는 개발 명령:

```bash
# 유닛 테스트 실행
swift test

# 릴리스 .app 번들 빌드 및 서명 검증
./scripts/build-app.sh
```

---

## 데이터 저장 위치 & 프라이버시

| 항목 | 저장 위치 | 비고 |
|---|---|---|
| API 키 | `~/Library/Application Support/ZeroType/secrets.json` | POSIX 권한 `0600` (본인만 읽기/쓰기) |
| API 키 환경변수 폴백 | `GEMINI_API_KEY`, `OPENAI_API_KEY`, `GROQ_API_KEY` | 파일 키가 없을 때 자동 사용 |
| 히스토리 | `~/Library/Application Support/ZeroType/history.json` | 최근 50건, 메뉴바 `비우기`로 삭제 가능 |
| 앱 설정 | `UserDefaults` (`com.zerotype.settings.v1`) | 단축키, 모델명, 폴백 순서, 사전 등 |
| 녹음 임시 파일 | `/tmp` (`zerotype-<uuid>.wav`) | 녹음 종료/취소 즉시 삭제 |

- **클립보드 보호**: 자동 붙여넣기 후 약 `350ms` 뒤, 사용자가 새로 복사하지 않은 경우(`changeCount` 동일)에만 기존 클립보드를 복원합니다.
- **Git 안전**: `.gitignore`에 `.env*`, `secrets.json`, API 키/자격증명(`*apikey*`, `*api_key*`, `*credentials*.json`, `*secret*.json`), 서명 키/프로비저닝(`*.pem`, `*.key`, `*.p8`, `*.p12`, `*.cer`, `*.crt`, `*.mobileprovision`, `*.provisionprofile`), 개인 로컬 설정(`*.local.xcconfig`, `*.local`), 런타임 데이터(`history.json`, `settings.json`, `bridge-*.json`), 오디오 파일(`*.wav`, `*.m4a` 등), 빌드/IDE 산출물(`.build/`, `.swiftpm/`, `dist/`, `DerivedData/` 등)이 등록되어 있습니다. API 키는 저장소 외부(`~/Library/Application Support/ZeroType/`)에만 저장됩니다.

---

## 트러블슈팅 (FAQ)

- **자동 붙여넣기가 안 되고 클립보드 복사만 돼요**
  - `설정...` → `권한` 탭에서 **손쉬운 사용 (Accessibility)**이 `허용됨`인지 확인하세요.
- **앱을 다시 빌드(`build-app.sh`)한 뒤 단축키/붙여넣기가 안 돼요**
  - ad-hoc 서명이 변경되어 macOS가 이전 앱 권한을 유지한 경우입니다. **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용**에서 `ZeroType`을 제거(`-`) 후 다시 추가(`+`)하세요.
- **Speak-to-Edit이 일반 받아쓰기로 동작해요**
  - `설정...` → `일반` 탭의 `선택 텍스트 음성 편집` 토글이 켜져 있는지, 손쉬운 사용 권한이 허용되어 있는지 확인하세요.
  - 메뉴바의 `받아쓰기 시작` 버튼 대신 **글로벌 단축키**로 시작해야 선택 영역을 잃지 않습니다.
- **`429` 한도 초과 / 일시적 서버 오류가 자꾸 떠요**
  - `AI 엔진` 탭에서 다른 제공자(예: `Groq` 또는 `OpenAI`)의 API 키를 하나 더 등록하고 **자동 폴백**을 켜두면 끊기지 않습니다.
- **실수로 단축키를 톡 눌렀어요**
  - `0.35초` 미만의 짧은 입력이나 완전 무음은 자동으로 무시됩니다. 길게 눌렀다면 `Esc`로 즉시 취소할 수 있습니다.

---

## iPhone (iOS 앱 + 커스텀 키보드) 설치 및 사용 가이드

ZeroType은 `ZeroTypeCore`(AI 클라이언트·자동 폴백·프롬프트·저장소)를 macOS와 공유하며, **iOS 단독 앱 + 커스텀 키보드 익스텐션(`ZeroTypeKeyboard`)** 타겟을 함께 제공합니다.

### 1. Xcode에서 열고 서명 설정하기

```bash
open iOS/ZeroTypeiOS.xcodeproj
```

1. 개인 Apple ID로 설치할 경우 [iOS/Config.xcconfig](iOS/Config.xcconfig)를 직접 수정하지 말고, Git에서 제외되는 `iOS/Config.local.xcconfig` 파일을 만들어 본인만의 값을 입력하세요:
   ```text
   DEVELOPMENT_TEAM = <본인_TEAM_ID>
   BUNDLE_ID_PREFIX = com.<본인이름>.zerotype
   APP_GROUP_ID = group.com.<본인이름>.zerotype.shared
   ```
2. Xcode 왼쪽 프로젝트 내비게이터에서 `ZeroTypeiOS` 선택 → **`ZeroTypeiOS`** 타겟과 **`ZeroTypeKeyboard`** 타겟 **둘 다**:
   - **Signing & Capabilities** → `Team`에서 본인 Apple ID(Personal Team 또는 유료 개발자 계정) 선택
   - **App Groups**에 위 `APP_GROUP_ID`와 동일한 그룹이 체크되어 있는지 확인
3. 연결된 iPhone을 실행 대상으로 선택하고 **Run (⌘R)** 합니다.

> **무료 Apple ID 서명 참고**: 실기기 설치 시 7일마다 Xcode에서 한 번씩 다시 빌드/서명해야 합니다 (유료 개발자 계정이면 TestFlight로 90일/1년 단위 유지 가능).  
> 프로젝트 파일을 다시 생성해야 할 때는 `python3 scripts/generate-ios-xcodeproj.py`를 실행하세요.

### 2. iPhone에서 키보드 활성화

1. ZeroType 앱을 한 번 실행하고 **설정** 탭에서 Gemini / Groq / OpenAI API 키를 저장합니다 (`App Group 공유 저장소 연결됨` 표시 확인).
2. **iOS 설정 → 일반 → 키보드 → 키보드 → 새로운 키보드 추가... → `ZeroType`** 추가
3. 추가된 **`ZeroType`** 탭 → **`전체 접근 허용`** 켜기 *(메인 앱과 App Group을 통해 받아쓰기 결과를 주고받기 위해 필요합니다)*

### 3. iPhone 사용법

- **카톡 / 슬랙 / 메일 / 메모 등에서 바로 입력 (커스텀 키보드)**
  1. 입력창에서 지구본(🌐)으로 `ZeroType` 키보드 전환
  2. **`말해서 바로 입력하기`** 탭 → ZeroType 앱이 열리며 자동 녹음 시작
  3. 말한 뒤 중지 버튼 탭 → 완료 배너가 뜨면 왼쪽 상단 뒤로가기로 이전 앱 복귀 → **커서 위치에 자동 입력!**
  4. *(Speak-to-Edit)* 텍스트를 먼저 드래그(선택)해둔 상태에서 키보드 버튼을 누르면 보라색 **`선택 텍스트 음성 편집`** 모드로 전환됩니다.
- **단독 앱으로 사용**
  - ZeroType 앱을 바로 열어 받아쓰기 → 복사/공유하거나, 하단의 **`앱 내에서 Speak-to-Edit 테스트`** 영역으로 원문을 음성 편집할 수 있습니다.
- **최근 기록 칩**: 키보드 중간의 가로 칩을 탭하면 최근 5개 결과를 바로 재입력할 수 있습니다.

