# 인직카와

Windows에서 할 일과 알림을 관리하는 데스크톱 위젯. 실행하면 할 일 탭이 먼저 열리고, 대화 탭에서는 인직카와와 한국어로 대화할 수 있어요.

## 실행하기

1. [**Windows용 Injikawa.exe 다운로드**](https://github.com/Joohy2/injikawa/releases/latest/download/Injikawa.exe)
2. 받은 `Injikawa.exe`를 더블클릭해요. 압축을 풀거나 PowerShell 창을 열 필요 없이 할 일 창이 열려요. 할 일과 알림에는 AI 연결이 필요 없어요.
3. Codex 대화는 설치된 Codex CLI와 각자의 ChatGPT 로그인을 사용해요. 로컬 모드와 채팅으로 할 일 추가 기능을 쓰려면 Ollama를 설치하고 `ollama pull qwen3:4b`로 모델을 받아요.

실행 파일은 Windows에 포함된 Windows PowerShell 5.1을 백그라운드에서 사용하고, 프로그램 파일과 사용자 설정은 `%LOCALAPPDATA%\Injikawa`에 둬요. 첫 배포 실행 파일에는 코드 서명이 없어요.

### 소스에서 실행하거나 빌드하기

- **Code → Download ZIP**으로 내려받아 모두 압축을 푼 뒤 `Launch.cmd`를 더블클릭하면 소스 버전을 실행할 수 있어요.
- Windows PowerShell에서 `.\Build-Exe.ps1`을 실행하면 `dist\Injikawa.exe`가 만들어져요.

### 창이 안 열리면

- PowerShell에서 `Get-ChildItem .\Launch.cmd, .\Injikawa.ps1`로 두 파일이 현재 폴더에 있는지 확인해요. 폴더가 다르면 압축을 푼 폴더로 이동한 뒤 실행해요.
- 오류가 안 보이면 `.\Launch.cmd --diagnose`를 실행해서 오류 첫 줄을 확인해요.
- 오류에 `not digitally signed` 또는 `PSSecurityException`이 나온다면 다운로드한 파일이 차단됐을 수 있어요. 출처와 코드를 확인한 GitHub ZIP에 한해, 탐색기에서 ZIP을 오른쪽 클릭해 **속성 → 차단 해제**가 보이면 선택하고 새 폴더에 다시 압축을 풀어요. 회사 PC 정책으로 스크립트 실행이 제한된다면 관리자에게 문의해요. [Microsoft의 실행 정책 설명](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies)

## 할 일 알림

새 할 일을 적고 **알림 설정**을 켜서 날짜와 시각을 고르세요. 이미 추가한 할 일은 항목 옆 **알림** 버튼에서 바로 날짜와 시간을 설정할 수 있어요. 알림을 끄려면 **알림 설정**을 끄고 저장하세요. **수정**에서는 제목도 바꿀 수 있어요.

할 일 카드나 왼쪽 **≡**를 누른 채 끌어서 순서를 바꿀 수 있어요. **⋯** 메뉴의 **중요 표시**는 순서를 바꾸지 않아요.

목록 위 **중요만 보기**를 켜면 중요 표시한 항목만 보여요. 창 모서리를 끌어 크기를 조절하거나, 오른쪽 위 **□**로 화면을 넓게 써요. 최대화를 해제하면 조절해 둔 크기로 돌아와요.

인직카와가 실행 중이면 알림 시간이 되었을 때 할 일 탭과 소리로 알려 줘요. 앱을 완전히 종료한 동안 지나간 알림은 다음에 앱을 실행하면 확인해요.

## 캐릭터 바꾸기

**설정**에서 캐릭터 이름을 입력하고 **저장**을 눌러요. **이미지 바꾸기**에서 25MB 이하의 PNG, JPG, BMP 파일을 고르면 위젯의 캐릭터 이미지가 바뀌어요. 배경이 투명한 캐릭터에는 투명 PNG가 잘 맞아요. 이름과 이미지는 다음에 실행해도 유지되고, **기본 캐릭터**를 누르면 처음 모습으로 돌아와요.

## 소스 공유와 개인 데이터

GitHub에 공유할 때는 소스와 이 README만 올려요. 할 일, 대화 기록, 대화 ID, 외형 설정, 사용자가 고른 이미지는 실행 폴더에만 생기고 `.gitignore`에서 제외돼요. 기본 말풍선 아이콘은 코드에 들어 있어요. 직접 만든 이미지나 재배포할 수 있는 이미지만 배포 파일에 포함하세요.
