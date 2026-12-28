import Foundation

/// The interface in Korean. The key is the English text in the source code, with `{1}` for its first value.
///
/// Style: polite and plain (합니다, 하세요). Names of menus, settings and apps are the ones macOS uses in Korean.
/// A particle right after a value is written both ways, `{1}(을/를)`, and `particle` picks the right one.
enum Korean {
    static let texts: [String: String] = [
        // Menu bar
        "Translate Area": "영역 번역",
        "Translate Last Area Again": "마지막 영역 다시 번역",
        "Translate Display": "디스플레이 번역",
        "Translate Window": "윈도우 번역",
        "Pick a Window…": "윈도우 선택…",
        "Allow Screen Recording…": "화면 기록 허용…",
        "Live Area…": "실시간 영역…",
        "Pause Live Area": "실시간 영역 일시 정지",
        "Resume Live Area": "실시간 영역 재개",
        "Stop Live Area": "실시간 영역 중단",
        "Translate into {1}": "{1}(으로/로) 번역",
        "More with Local AI": "로컬 AI로 더 보기",
        "Send Text to Claude": "Claude로 텍스트 보내기",
        "History…": "번역 기록…",
        "Settings…": "설정…",
        "Setup Guide…": "설정 가이드…",
        "Report a Problem…": "문제 신고…",
        "Quit Overgloss": "Overgloss 종료",
        "live area on": "실시간 영역 켜짐",
        "live area paused": "실시간 영역 일시 정지됨",
        "text goes to Claude in the cloud": "텍스트가 클라우드의 Claude로 전송됨",

        // The standard menus
        "Edit": "편집",
        "Copy": "복사",
        "Cut": "오려두기",
        "Paste": "붙여넣기",
        "Select All": "전체 선택",
        "Window": "윈도우",
        "Close": "닫기",
        "Minimize": "최소화",

        // Choosing an area
        "Drag over the text": "텍스트 위로 드래그하세요",
        "Click a window": "윈도우를 클릭하세요",
        "Drag instead": "대신 드래그",
        "Whole display": "전체 디스플레이",
        "Cancel": "취소",
        "Choose what to translate": "번역할 부분 선택",
        "Choose a window. Arrow keys go through them, Return translates.": "윈도우를 선택하세요. 화살표 키로 이동하고 Return 키로 번역합니다.",
        "{1}, {2} of {3}": "{1}, {3}개 중 {2}번째",
        "Area {1} by {2}": "영역 가로 {1}, 세로 {2}",
        "Drag over the text, or press Space to choose a window. Arrow keys place an area, Shift and arrow keys resize it, Return translates it or the whole display, Escape cancels.":
            "텍스트 위로 드래그하거나 스페이스 바를 눌러 윈도우를 선택하세요. 화살표 키로 영역을 옮기고, Shift와 화살표 키로 크기를 바꿉니다. Return 키를 누르면 그 영역이나 전체 디스플레이를 번역하고, Esc 키를 누르면 취소합니다.",

        // Overlay and toolbar
        "Reading…": "읽는 중…",
        "Translating…": "번역 중…",
        "{1} to {2}": "{1} → {2}",
        "{1} · Sent to {2}": "{1} · {2}(으로/로) 전송됨",
        "{1} · On-device": "{1} · 기기 내 처리",
        "Translation": "번역문",
        "Show the original (hold ⌥)": "원문 보기(⌥ 누르고 있기)",
        "Show the original": "원문 보기",
        "Show the translation": "번역문 보기",
        "Showing the original": "원문을 표시합니다",
        "Showing the translation": "번역문을 표시합니다",
        "Show a list to read and search (⌘F)": "읽고 검색할 수 있는 목록 보기(⌘F)",
        "Show the side panel": "사이드 패널 보기",
        "Hide the side panel": "사이드 패널 가리기",
        "Close (Esc)": "닫기(Esc)",
        "The text of this area was sent to {1}, with your own key. The picture stayed on this Mac.":
            "이 영역의 텍스트가 사용자의 키로 {1}에 전송되었습니다. 이미지는 이 Mac을 떠나지 않았습니다.",
        "Translated on this Mac. Nothing was sent anywhere.": "이 Mac에서 번역했습니다. 아무것도 외부로 전송되지 않았습니다.",
        "Choose one window in Apple’s own picker instead": "대신 Apple의 선택 화면에서 윈도우 하나를 고릅니다",
        "Use Local AI Now": "지금 로컬 AI 사용",
        "Copy Translation": "번역문 복사",
        "Copy Original": "원문 복사",
        "Copy translation": "번역문 복사",
        "Copy original": "원문 복사",
        "Copy the translation (⌘C)": "번역문 복사(⌘C)",
        "Copied": "복사됨",
        "Translate into": "번역 결과 언어",
        "Translate from": "원문 언어",
        "Detect Automatically": "자동 감지",
        "{1} is wrong": "{1}(이/가) 아님",
        "It is {1}": "{1}입니다",
        "Languages": "언어",
        "Change the languages": "언어 변경",
        "{1} is in this area, so nothing was sent to the cloud. This was done on your Mac.":
            "이 영역에 {1}(이/가) 있어서 클라우드로 아무것도 보내지 않고 이 Mac에서 번역했습니다.",
        "A notification or a widget is in this area, so nothing was sent to the cloud. This was done on your Mac.":
            "이 영역에 알림이나 위젯이 있어서 클라우드로 아무것도 보내지 않고 이 Mac에서 번역했습니다.",
        "Overgloss couldn’t tell which apps are in this area, so nothing was sent to the cloud. This was done on your Mac.":
            "이 영역에 어떤 앱이 있는지 알 수 없어서 클라우드로 아무것도 보내지 않고 이 Mac에서 번역했습니다.",
        "Original: {1}": "원문: {1}",
        "1 block translated.": "텍스트 1개를 번역했습니다.",
        "{1} blocks translated.": "텍스트 {1}개를 번역했습니다.",
        "Sent to {1}.": "{1}(으로/로) 전송되었습니다.",
        "Read aloud": "소리 내어 읽기",
        "Read the translation aloud (⌘R)": "번역문을 소리 내어 읽기(⌘R)",
        "Read Translation Aloud": "번역문 소리 내어 읽기",
        "Read Original Aloud": "원문 소리 내어 읽기",
        "Stop Reading": "읽기 중단",
        "Stop reading": "읽기 중단",
        "Stop reading (Esc)": "읽기 중단(Esc)",

        // Rules for one app
        "Always for this app": "이 앱에 항상 적용",
        "Always for {1}": "{1}에 항상 적용",
        "Source Language": "원문 언어",
        "Show Translations": "번역 표시",
        "As in Settings": "설정과 같게",
        "Keep Out of History": "번역 기록에 남기지 않음",
        "Never Sent to the Cloud": "클라우드로 보내지 않음",
        "Never Send to the Cloud": "클라우드로 보내지 않음",
        "Never Translate This App": "이 앱은 번역하지 않음",
        "Never translated": "번역하지 않음",
        "Always {1}": "항상 {1}",
        "Not in the history": "번역 기록에 남기지 않음",
        "On top of the text": "원문 위에",
        "In a side panel": "사이드 패널에",
        "Messages": "메시지",
        "{1} will not be translated. You can change this in Settings.": "이제 {1}(은/는) 번역하지 않습니다. 설정에서 바꿀 수 있습니다.",

        // Side panel
        "Search": "검색",
        "Search original and translation": "원문과 번역문 검색",
        "Copy all rows (⌘C)": "모든 행 복사(⌘C)",
        "Copy the chosen rows (⌘C)": "선택한 행 복사(⌘C)",
        "Originals and translations": "원문과 번역문",
        "Nothing translated yet.": "아직 번역한 내용이 없습니다.",
        "No matches.": "일치하는 항목이 없습니다.",

        // Live area
        "Live area": "실시간 영역",
        "Live area on.": "실시간 영역을 켰습니다.",
        "Live area on. The menu bar item pauses and stops it.": "실시간 영역을 켰습니다. 메뉴 막대에서 일시 정지하거나 중단할 수 있습니다.",
        "Live area paused": "실시간 영역 일시 정지됨",
        "Live area paused.": "실시간 영역을 일시 정지했습니다.",
        "Live area stopped": "실시간 영역 중단됨",
        "Live area stopped.": "실시간 영역을 중단했습니다.",
        "Live area stopped, because the display changed.": "디스플레이가 바뀌어 실시간 영역을 중단했습니다.",
        "Live: {1} to {2}": "실시간: {1} → {2}",
        "Live: translating…": "실시간: 번역 중…",
        "Live: nothing to translate": "실시간: 번역할 내용 없음",
        "Live: waiting for text": "실시간: 텍스트 기다리는 중",
        "Pause": "일시 정지",
        "Resume": "재개",
        "Stop": "중단",
        "Pause live area": "실시간 영역 일시 정지",
        "Resume live area": "실시간 영역 재개",
        "Stop live area": "실시간 영역 중단",

        // Shortcuts
        "Translate an area": "영역 번역",
        "Translate the last area again": "마지막 영역 다시 번역",
        "Translate the display": "디스플레이 번역",
        "Translate the front window": "맨 앞 윈도우 번역",
        "Start or pause a live area": "실시간 영역 시작 또는 일시 정지",
        "Stop the live area": "실시간 영역 중단",
        "Press keys…": "키를 누르세요…",
        "None": "없음",
        "Space": "스페이스 바",
        "Key {1}": "키 {1}",
        "Click, then press the new shortcut. Delete removes it, Esc keeps the old one.":
            "클릭한 다음 새 단축키를 누르세요. Delete 키로 삭제하고, Esc 키로 이전 단축키를 유지합니다.",
        "Click a shortcut, then press the new keys. Use Control, Option or Command. Delete removes it.":
            "단축키를 클릭한 다음 새 키를 누르세요. Control, Option 또는 Command 키를 함께 사용하세요. Delete 키를 누르면 삭제됩니다.",
        "Another action uses the same shortcut.": "다른 동작이 같은 단축키를 사용합니다.",
        "Another app already uses this shortcut. Choose a different one.": "다른 앱이 이미 이 단축키를 사용합니다. 다른 단축키를 선택하세요.",

        // Setup
        "Welcome to Overgloss": "Overgloss 시작하기",
        "Back": "뒤로",
        "Skip": "건너뛰기",
        "Continue": "계속",
        "Done": "완료",
        "Step {1} of {2}": "{2}단계 중 {1}단계",
        "Translate anything on your screen": "화면의 모든 텍스트를 번역하세요",
        "Press a shortcut, pick an area, and the translation appears on top of the original text.": "단축키를 누르고 영역을 선택하면 원문 위에 번역이 나타납니다.",
        "Everything is read and translated on this Mac.": "모든 텍스트를 이 Mac에서 읽고 번역합니다.",
        "Overgloss goes online only for something you ask for, such as an AI model.": "Overgloss는 AI 모델 다운로드처럼 사용자가 요청한 작업에만 인터넷에 연결합니다.",
        "Pictures and text are forgotten when you close a translation.": "번역을 닫으면 이미지와 텍스트를 지웁니다.",
        "Which language do you want to read?": "어떤 언어로 읽고 싶으세요?",
        "Overgloss translates into this language. You can change it at any time from the menu bar.": "Overgloss가 이 언어로 번역합니다. 메뉴 막대에서 언제든지 바꿀 수 있습니다.",
        "This Mac can’t translate into {1} yet. Choose another language for now.": "이 Mac은 아직 {1}(으로/로) 번역할 수 없습니다. 우선 다른 언어를 선택하세요.",
        "Needs an AI model, {1}. It is downloaded once and then works offline.": "AI 모델({1})이 필요합니다. 한 번만 다운로드하면 인터넷 없이도 작동합니다.",
        "Let Overgloss see the screen": "Overgloss가 화면을 볼 수 있게 허용하세요",
        "To read text on the screen, Overgloss needs the Screen Recording permission. It looks only when you ask it to. It never records video and never saves a picture.":
            "화면의 텍스트를 읽으려면 화면 기록 권한이 필요합니다. Overgloss는 사용자가 요청할 때만 화면을 보며, 동영상을 녹화하거나 이미지를 저장하지 않습니다.",
        "Permission granted": "권한이 허용됨",
        "Open System Settings": "시스템 설정 열기",
        "If macOS doesn’t ask:": "macOS가 묻지 않는 경우:",
        "1. Open System Settings, Privacy & Security, Screen & System Audio Recording.": "1. 시스템 설정에서 개인정보 보호 및 보안, 화면 및 시스템 오디오 녹음을 여세요.",
        "2. Turn on Overgloss. If it isn’t in the list, click + and choose it.": "2. Overgloss를 켜세요. 목록에 없으면 +를 클릭하고 선택하세요.",
        "3. Come back here. macOS may want Overgloss to reopen first.": "3. 이 화면으로 돌아오세요. macOS가 먼저 Overgloss를 다시 열라고 할 수 있습니다.",
        "Quit and Reopen Overgloss": "Overgloss 종료 후 다시 열기",
        "macOS may ask again from time to time whether Overgloss should keep this permission. That is normal.":
            "이 권한을 계속 허용할지 macOS가 가끔 다시 물을 수 있습니다. 정상적인 동작입니다.",
        "Which languages do you often see?": "어떤 언어를 자주 보시나요?",
        "Overgloss detects the language by itself. Ticking the ones you meet helps with short labels, and prepares their downloads.":
            "언어는 자동으로 감지됩니다. 자주 보는 언어를 선택하면 짧은 텍스트를 더 잘 알아보고, 필요한 다운로드도 준비합니다.",
        "Looking up languages…": "언어를 찾는 중…",
        "Get the languages": "언어 받기",
        "Apple’s languages are downloaded by macOS, which shows their size and asks first.": "Apple의 언어는 macOS가 크기를 보여 주고 먼저 확인한 다음 다운로드합니다.",
        "For languages Apple can’t read, Overgloss gets a small file from GitHub.": "Apple이 읽지 못하는 언어는 Overgloss가 GitHub에서 작은 파일을 받습니다.",
        "You chose the AI model for everything. It runs on this Mac.": "모든 번역에 AI 모델을 선택했습니다. 이 모델은 이 Mac에서 실행됩니다.",
        "Apple can’t translate all of your languages. An AI model that runs on this Mac does the rest.":
            "선택한 언어 중 일부는 Apple이 번역하지 못합니다. 나머지는 이 Mac에서 실행되는 AI 모델이 번역합니다.",
        "After the download, translating works without a connection.": "다운로드한 뒤에는 인터넷 연결 없이 번역할 수 있습니다.",
        "The AI model comes from huggingface.co. The site sees your internet address and which file you get, never your text.":
            "AI 모델은 huggingface.co에서 받습니다. 이 사이트는 사용자의 인터넷 주소와 받는 파일을 알 수 있지만, 텍스트는 볼 수 없습니다.",
        "You can continue while a download runs.": "다운로드하는 동안에도 계속 진행할 수 있습니다.",
        "Tick a language you read to see what it needs.": "자주 보는 언어를 선택하면 필요한 항목이 표시됩니다.",
        "Your shortcuts": "단축키",
        "They work in every app. Click one to change it. Settings has more.": "모든 앱에서 작동합니다. 클릭하면 바꿀 수 있습니다. 설정에 더 많은 단축키가 있습니다.",
        "Try it": "사용해 보기",
        "This is a picture of a dialog. On your screen, you would press {1} and drag over it.":
            "대화상자를 찍은 그림입니다. 실제 화면에서는 {1}(을/를) 누르고 그 위로 드래그하면 됩니다.",
        "This is a picture of a dialog. On your screen, you would press the shortcut and drag over it.":
            "대화상자를 찍은 그림입니다. 실제 화면에서는 단축키를 누르고 그 위로 드래그하면 됩니다.",
        "Translate This": "번역하기",
        "Get It…": "받기…",
        "Translated on this Mac": "이 Mac에서 번역됨",
        "Overgloss stays in the menu bar.": "Overgloss는 메뉴 막대에 있습니다.",

        // Downloads
        "Download Languages": "언어 다운로드",
        "Download the AI Model": "AI 모델 다운로드",
        "Download {1}": "{1} 다운로드",
        "Download": "다운로드",
        "Download…": "다운로드…",
        "Downloading…": "다운로드 중…",
        "Download of {1}": "{1} 다운로드",
        "Ready": "준비됨",
        "Not available": "사용할 수 없음",
        "Not downloaded": "다운로드 안 됨",
        "Try Again": "다시 시도",
        "Delete": "삭제",
        "Remove": "제거",
        "Remove…": "제거…",
        "Remove {1}": "{1} 제거",
        "Remove {1}?": "{1}(을/를) 제거하시겠습니까?",
        "Not downloaded yet. Check your connection and try again.": "아직 다운로드되지 않았습니다. 인터넷 연결을 확인하고 다시 시도하세요.",
        "The languages aren’t downloaded yet. Check your connection and try again.": "언어가 아직 다운로드되지 않았습니다. 인터넷 연결을 확인하고 다시 시도하세요.",
        "macOS is downloading these languages. The translation appears when they are ready.": "macOS가 언어를 다운로드하는 중입니다. 준비되면 번역이 나타납니다.",
        "macOS asks before it downloads these languages. After that, translating works without a connection.":
            "macOS가 언어를 다운로드하기 전에 먼저 확인합니다. 그다음부터는 인터넷 연결 없이 번역할 수 있습니다.",
        "{1} needs {2} of free space. You have {3}.": "{1}에는 {2}의 여유 공간이 필요합니다. 현재 남은 공간은 {3}입니다.",
        "The download was interrupted. Check your connection, then resume.": "다운로드가 중단되었습니다. 인터넷 연결을 확인한 다음 재개하세요.",
        "The downloaded file was damaged and has been deleted. Try again.": "다운로드한 파일이 손상되어 삭제했습니다. 다시 시도하세요.",
        "The download server didn’t send the file. Try again later.": "다운로드 서버가 파일을 보내지 않았습니다. 나중에 다시 시도하세요.",
        "The file couldn’t be saved on this Mac.": "이 Mac에 파일을 저장할 수 없습니다.",
        "Another copy of Overgloss is downloading this file.": "다른 Overgloss가 이 파일을 다운로드하고 있습니다.",
        "{1}%, {2} of {3}": "{1}%, {3} 중 {2}",
        "Checking the file…": "파일 확인 중…",
        "Download paused at {1}%": "{1}%에서 다운로드 일시 정지됨",
        "Download failed": "다운로드 실패",

        // Data for reading
        "Beta": "베타",
        "Beta: it works, but expect some wrong letters and numbers.": "베타: 사용할 수 있지만 글자나 숫자를 잘못 읽을 수 있습니다.",
        "Not yet: {1}.": "아직 지원하지 않음: {1}.",
        "Read {1}, {2}": "{1} 읽기, {2}",
        "Read {1}": "{1} 읽기",
        "Reading {1}": "{1} 읽기",
        "Download for reading {1}": "{1} 읽기용 다운로드",
        "Download the data for reading {1}": "{1} 읽기용 데이터 다운로드",
        "Pause the download for reading {1}": "{1} 읽기용 다운로드 일시 정지",
        "Checking the data for reading {1}": "{1} 읽기용 데이터 확인 중",
        "Resume the download for reading {1}": "{1} 읽기용 다운로드 재개",
        "Delete the data for reading {1}": "{1} 읽기용 데이터 삭제",
        "Try the download for reading {1} again": "{1} 읽기용 다운로드 다시 시도",
        "Remove the data for reading {1}": "{1} 읽기용 데이터 제거",
        "The data is downloaded once, from raw.githubusercontent.com. Reading then works without a connection.":
            "데이터는 raw.githubusercontent.com에서 한 번만 다운로드합니다. 그다음부터는 인터넷 연결 없이 읽을 수 있습니다.",

        // Settings
        "Overgloss Settings": "Overgloss 설정",
        "General": "일반",
        "Engines": "엔진",
        "Glossary": "용어집",
        "Overlay": "오버레이",
        "Shortcuts": "단축키",
        "Privacy": "개인정보",
        "About": "정보",
        "Start at login": "로그인 시 시작",
        "macOS didn’t allow this.": "macOS가 허용하지 않았습니다.",
        "Open Login Items": "로그인 항목 열기",
        "Screen Recording": "화면 기록",
        "Allowed": "허용됨",
        "Setup guide": "설정 가이드",
        "Open…": "열기…",
        "Languages I read": "자주 보는 언어",
        "On this Mac": "이 Mac에 있는 항목",
        "Show translations": "번역 표시",
        "Hold Option to see the original. The side panel also opens when a translation has no room on the screen.":
            "Option 키를 누르고 있으면 원문이 보입니다. 화면에 번역을 넣을 자리가 없을 때도 사이드 패널이 열립니다.",
        "None yet. Translate something in an app, then use the window button in the toolbar.": "아직 없습니다. 앱에서 텍스트를 번역한 다음 도구 막대의 윈도우 버튼을 사용하세요.",
        "Always for one app": "앱별 설정",
        "Remove the rule for {1}": "{1} 설정 제거",
        "Licence": "라이선스",
        "Source code": "소스 코드",
        "Third-party licences": "타사 라이선스",
        "Third-Party Licences": "타사 라이선스",
        "Show…": "보기…",
        "Not included in this build.": "이 빌드에는 포함되어 있지 않습니다.",
        "Report a problem": "문제 신고",
        "Report a Problem": "문제 신고",
        "Show Report…": "보고서 보기…",
        "Shows versions, times, counts and error codes to copy. Never text from your screen, and nothing is sent.":
            "복사할 수 있는 버전, 시간, 횟수, 오류 코드를 보여 줍니다. 화면의 텍스트는 들어 있지 않으며 아무것도 전송되지 않습니다.",
        "Copy this report and paste it into a new issue on GitHub. Add what you did, what happened, and what you expected. Issues are public, so leave out private text and pictures of it.":
            "이 보고서를 복사해 GitHub의 새 이슈에 붙여넣으세요. 무엇을 했는지, 어떤 일이 일어났는지, 무엇을 기대했는지 적어 주세요. 이슈는 누구나 볼 수 있으니 사적인 텍스트나 이미지는 넣지 마세요.",
        "The report": "보고서",
        "Versions, times, counts and error codes. No text from your screen. Overgloss sends nothing by itself.":
            "버전, 시간, 횟수, 오류 코드만 있습니다. 화면의 텍스트는 없습니다. Overgloss가 스스로 보내는 것은 없습니다.",
        "New Issue on GitHub": "GitHub에 새 이슈 만들기",

        // Privacy
        "What leaves this Mac": "이 Mac 밖으로 나가는 것",
        "What stays on this Mac": "이 Mac에만 남는 것",
        "You turned on Claude. The text of every area you translate goes to Anthropic, never the picture. A live area always stays here. So do areas with a password manager, a notification, a widget or an app on your list. You can change this under Engines.":
            "Claude를 켰습니다. 번역하는 모든 영역의 텍스트가 Anthropic으로 전송되며, 이미지는 전송되지 않습니다. 실시간 영역은 항상 이 Mac에서 처리합니다. 암호 관리 앱, 알림, 위젯 또는 목록에 있는 앱이 포함된 영역도 마찬가지입니다. 엔진에서 바꿀 수 있습니다.",
        "Reading the text always happens on this Mac.": "텍스트를 읽는 작업은 항상 이 Mac에서 이루어집니다.",
        "Everything on your screen, unless you turn on the optional cloud engine under Engines. Text is read by Apple Vision or Tesseract, and translated by Apple Translation or the local AI, all on the device.":
            "엔진에서 선택 사항인 클라우드 엔진을 켜지 않는 한, 화면의 모든 내용이 이 Mac에만 남습니다. Apple Vision이나 Tesseract가 텍스트를 읽고, Apple 번역이나 로컬 AI가 번역하며, 모두 기기에서 이루어집니다.",
        "Otherwise Overgloss goes online only to download what you asked for: an AI model from huggingface.co, or a reading language from raw.githubusercontent.com. The site sees your internet address and which file you get. macOS downloads Apple’s languages by itself when you ask for them.":
            "그 밖에는 사용자가 요청한 것을 다운로드할 때만 인터넷에 연결합니다. AI 모델은 huggingface.co에서, 읽기용 언어 데이터는 raw.githubusercontent.com에서 받습니다. 이 사이트는 사용자의 인터넷 주소와 받는 파일을 알 수 있습니다. Apple의 언어는 사용자가 요청하면 macOS가 직접 다운로드합니다.",
        "Pictures and text are kept in memory only, until you close the translation or stop the live area. The one exception is the history below, if you turn it on. Finished translations are remembered until you quit, so the same text is not translated twice.":
            "이미지와 텍스트는 번역을 닫거나 실시간 영역을 중단할 때까지 메모리에만 있습니다. 유일한 예외는 아래의 번역 기록을 켠 경우입니다. 같은 텍스트를 두 번 번역하지 않도록, 끝난 번역은 앱을 종료할 때까지 기억합니다.",
        "Apple may collect the app’s name and the language pair, but never the text.": "Apple은 앱 이름과 번역에 쓰인 두 언어(원문과 번역문)를 수집할 수 있지만, 텍스트는 수집하지 않습니다.",
        "Translations in memory": "메모리에 있는 번역",
        "Forget Now": "지금 지우기",
        "Forgotten": "지웠음",

        // History
        "History": "번역 기록",
        "1 day": "1일",
        "{1} days": "{1}일",
        "Keep a history of translations": "번역 기록 저장",
        "Delete the saved history too?": "저장된 번역 기록도 삭제하시겠습니까?",
        "Delete All": "모두 삭제",
        "Delete All…": "모두 삭제…",
        "Keep Until It Expires": "만료될 때까지 유지",
        "Nothing new is saved from now on. What is there is deleted after {1}, or now.": "이제부터 새 번역은 저장되지 않습니다. 저장된 기록은 {1} 후에 삭제되며, 지금 삭제할 수도 있습니다.",
        "Delete entries after": "다음 기간 후 기록 삭제",
        "Show History…": "번역 기록 보기…",
        "The history couldn’t be changed. Check that the disk isn’t full, then try again.": "번역 기록을 변경할 수 없습니다. 디스크에 남은 공간이 있는지 확인하고 다시 시도하세요.",
        "Off unless you turn it on. It saves the text and translation of everything you translate, in a file that only your user account can open. The file isn’t encrypted. Overgloss can’t recognise passwords or private messages, so they are saved too. Pictures and live areas are never saved. To leave out an app, use the window button in the toolbar.":
            "직접 켜기 전에는 꺼져 있습니다. 번역하는 모든 텍스트의 원문과 번역문을 이 사용자 계정만 열 수 있는 파일에 저장합니다. 파일은 암호화되지 않습니다. Overgloss는 암호나 사적인 메시지를 구별하지 못하므로 이런 내용도 저장됩니다. 이미지와 실시간 영역은 저장되지 않습니다. 특정 앱을 제외하려면 도구 막대의 윈도우 버튼을 사용하세요.",
        "Delete the whole history?": "번역 기록을 모두 삭제하시겠습니까?",
        "You can’t undo this.": "이 작업은 취소할 수 없습니다.",
        "Search the history": "번역 기록 검색",
        "Saved translations": "저장된 번역",
        "Choose an entry to read it.": "항목을 선택하면 내용이 표시됩니다.",
        "Nothing here yet. What you translate from now on appears here.": "아직 기록이 없습니다. 이제부터 번역하는 내용이 여기에 나타납니다.",
        "The history is off. Nothing you translate is saved.": "번역 기록이 꺼져 있습니다. 번역한 내용은 저장되지 않습니다.",
        "Open Settings…": "설정 열기…",

        // Glossary
        "Your own translations for names and terms. Apple Translation uses an entry only when it is the whole text, such as a button. The local AI also uses it inside sentences, most of the time.":
            "이름과 용어를 원하는 대로 번역할 수 있습니다. Apple 번역은 버튼처럼 텍스트 전체가 항목과 같을 때만 사용합니다. 로컬 AI는 문장 안에서도 대체로 사용합니다.",
        "Search the glossary": "용어집 검색",
        "Add…": "추가…",
        "Edit…": "편집…",
        "Import…": "가져오기…",
        "Export": "내보내기",
        "As CSV…": "CSV로…",
        "As TSV…": "TSV로…",
        "Overgloss Glossary": "Overgloss 용어집",
        "The file couldn’t be saved. Choose another folder and try again.": "파일을 저장할 수 없습니다. 다른 폴더를 선택하고 다시 시도하세요.",
        "No entries yet. Add one, or import a CSV or TSV file with a term, its translation and a language code in each row.":
            "아직 항목이 없습니다. 항목을 추가하거나, 각 행에 용어, 번역, 언어 코드가 있는 CSV 또는 TSV 파일을 가져오세요.",
        "Glossary entries": "용어집 항목",
        "The glossary is full. It holds {1} entries. Remove some first.": "용어집이 가득 찼습니다. 최대 {1}개까지 저장할 수 있습니다. 먼저 몇 개를 제거하세요.",
        "The file couldn’t be opened. Copy it to another folder and try again.": "파일을 열 수 없습니다. 다른 폴더로 복사한 다음 다시 시도하세요.",
        "{1} added": "{1}개 추가됨",
        "{1} replaced": "{1}개 대체됨",
        "{1} skipped, because the term, its translation or a known language code is missing": "용어, 번역 또는 올바른 언어 코드가 없어 {1}개 건너뜀",
        "{1} left out, because the glossary holds {2}": "용어집에는 {2}개까지만 저장할 수 있어 {1}개 제외됨",
        "Keep as it is": "번역하지 않고 그대로 두기",
        "Whole text only": "텍스트 전체가 같을 때만",
        "Every language": "모든 언어",
        "Term": "용어",
        "Also use inside sentences": "문장 안에서도 사용",
        "When translating into": "이 언어로 번역할 때",
        "That is too long. Use up to {1} letters.": "너무 깁니다. {1}자까지 입력할 수 있습니다.",
        "Found as a whole word. A term in small letters is also found with capitals. Turn “inside sentences” off for words with several meanings, such as “run”: the AI would use your word for all of them.":
            "단어 전체가 일치할 때 찾습니다. 소문자로 쓴 용어는 대문자로 쓰여 있어도 찾습니다. ‘run’처럼 뜻이 여러 개인 단어는 ‘문장 안에서도 사용’을 끄세요. 그러지 않으면 AI가 모든 뜻에 같은 번역을 사용합니다.",
        "Add": "추가",
        "Save": "저장",
        "Overgloss can’t read this file. In your spreadsheet app, save the list as “CSV UTF-8” or as Unicode text, then import that.":
            "이 파일을 읽을 수 없습니다. 스프레드시트 앱에서 목록을 ‘CSV UTF-8’ 또는 유니코드 텍스트로 저장한 다음 그 파일을 가져오세요.",
        "This file is too large for a glossary.": "용어집으로 쓰기에는 파일이 너무 큽니다.",
        "No entries found. Put the term in the first column and its translation in the second.": "항목을 찾을 수 없습니다. 첫 번째 열에 용어를, 두 번째 열에 번역을 넣으세요.",

        // Engines and AI models
        "Apple Translation": "Apple 번역",
        "Your Glossary": "내 용어집",
        "Translate with": "번역 엔진",
        "Automatic": "자동",
        "Local AI for everything": "모두 로컬 AI로",
        "Claude, in the cloud": "클라우드의 Claude",
        "The text of every area you translate is sent to Anthropic, except from the apps below. A failure is never repaired by another engine without asking you.":
            "아래 앱을 제외하고, 번역하는 모든 영역의 텍스트가 Anthropic으로 전송됩니다. 실패하더라도 사용자에게 묻지 않고 다른 엔진으로 바꾸지 않습니다.",
        "Automatic uses Apple Translation, and the local AI for Chinese and for languages Apple doesn’t have. Both work on this Mac and send nothing anywhere.":
            "자동은 Apple 번역을 사용하고, 중국어와 Apple이 지원하지 않는 언어에는 로컬 AI를 사용합니다. 둘 다 이 Mac에서 작동하며 아무것도 외부로 보내지 않습니다.",
        "Local AI models": "로컬 AI 모델",
        "AI model, {1}": "AI 모델, {1}",
        "The AI model": "AI 모델",
        "Small and fast, less accurate": "작고 빠르지만 정확도는 낮음",
        "Much more accurate, slower": "훨씬 정확하지만 더 느림",
        "The largest, for Macs with a lot of memory": "가장 큰 모델, 메모리가 많은 Mac용",
        "This frees {1}. You can download it again.": "{1}의 저장 공간이 확보됩니다. 언제든지 다시 다운로드할 수 있습니다.",
        "In use": "사용 중",
        "slow on this Mac": "이 Mac에서 느림",
        "fast on this Mac": "이 Mac에서 빠름",
        "{1} tokens a second": "초당 {1}토큰",
        "trying it out…": "속도 측정 중…",
        "Use This": "이 모델 사용",
        "Start with {1}. The app then knows how fast this Mac is.": "{1}(으로/로) 시작하세요. 그러면 앱이 이 Mac의 속도를 알 수 있습니다.",
        "This Mac is fast enough for {1}, which translates better.": "이 Mac은 더 잘 번역하는 {1}(을/를) 쓸 만큼 빠릅니다.",
        "Models come from huggingface.co. The site sees your internet address and which file you get, never your text.":
            "모델은 huggingface.co에서 받습니다. 이 사이트는 사용자의 인터넷 주소와 받는 파일을 알 수 있지만, 텍스트는 볼 수 없습니다.",
        "It translates the languages Apple doesn’t have, on this Mac. It is downloaded once, from huggingface.co, and then works without a connection.":
            "Apple이 지원하지 않는 언어를 이 Mac에서 번역합니다. huggingface.co에서 한 번만 다운로드하면 인터넷 연결 없이 작동합니다.",
        "You can close this window. The download goes on.": "이 윈도우를 닫아도 다운로드는 계속됩니다.",

        // Cloud engine
        "Cloud engine": "클라우드 엔진",
        "Set Up…": "설정하기…",
        "Set up the cloud engine": "클라우드 엔진 설정하기",
        "Claude, with your own key": "Claude, 사용자의 키로 사용",
        "Off. Nothing is sent.": "꺼짐. 아무것도 전송되지 않습니다.",
        "Optional. It can translate better, but sends the text of the area to Anthropic and costs money on your own account. You see the details before you turn it on.":
            "선택 사항입니다. 더 나은 번역을 얻을 수 있지만, 영역의 텍스트가 Anthropic으로 전송되고 사용자의 계정에 요금이 부과됩니다. 켜기 전에 자세한 내용을 볼 수 있습니다.",
        "Translate with Claude in the cloud": "클라우드의 Claude로 번역",
        "What is sent": "전송되는 내용",
        "The text Overgloss reads in the area you translate, and the glossary entries in it. Never the picture. Overgloss doesn’t add which app it is from.":
            "번역하는 영역에서 읽은 텍스트와 그 안에 있는 용어집 항목입니다. 이미지는 보내지 않으며, 어떤 앱의 텍스트인지도 알리지 않습니다.",
        "To whom": "받는 곳",
        "Only to Anthropic, the company behind Claude. Overgloss has no server and sees nothing.": "Claude를 만든 회사인 Anthropic에만 전송됩니다. Overgloss는 서버가 없으며 아무것도 보지 않습니다.",
        "How long it is kept": "보관 기간",
        "What it costs": "비용",
        "Anthropic charges your own account: {1} for 2,000 characters with {2}. This is an estimate.":
            "Anthropic이 사용자의 계정에 청구합니다. {2} 기준으로 2,000자에 {1}입니다. 이 금액은 추정치입니다.",
        "What stays here": "전송되지 않는 내용",
        "Live areas, and areas with Messages, a password manager or a notification in them. Email addresses, phone and card numbers and common kinds of keys are replaced before sending, but this can’t find everything.":
            "실시간 영역, 그리고 메시지 앱, 암호 관리 앱 또는 알림이 포함된 영역입니다. 이메일 주소, 전화번호, 카드 번호와 흔한 형식의 키는 보내기 전에 다른 문자로 바꾸지만, 모두 찾아내지는 못합니다.",
        "Model": "모델",
        "Claude Opus 5.6, the best": "Claude Opus 5.6, 가장 뛰어남",
        "Claude Haiku 5.5, fast and cheap": "Claude Haiku 5.5, 빠르고 저렴함",
        "Your Claude API key": "Claude API 키",
        "Paste your key": "키 붙여넣기",
        "Kept in the login keychain of this Mac.": "이 Mac의 로그인 키체인에 보관됩니다.",
        "Get a key": "키 발급받기",
        "I want the text of areas I translate to be sent to Anthropic": "번역하는 영역의 텍스트를 Anthropic으로 보내는 데 동의합니다",
        "How Anthropic keeps data": "Anthropic의 데이터 보관 방식",
        "Test Key and Turn On": "키 확인 후 켜기",
        "It is not used to train models unless you allow that at Anthropic. Text its safety checks flag can be kept longer.":
            "Anthropic에서 직접 허용하지 않는 한 모델 학습에 사용되지 않습니다. 안전 검사에서 표시된 텍스트는 더 오래 보관될 수 있습니다.",
        "With Claude Opus 5.6, Anthropic keeps the text for up to 30 days, and this can’t be turned off. {1}":
            "Claude Opus 5.6을 사용하면 Anthropic이 텍스트를 최대 30일 동안 보관하며, 보관하지 않도록 설정할 수 없습니다. {1}",
        "Count on up to 30 days. Only organisations with a special agreement can have Claude Haiku 5.5 without that. {1}":
            "최대 30일 동안 보관된다고 생각하세요. 특별 계약을 맺은 조직만 Claude Haiku 5.5를 보관 없이 사용할 수 있습니다. {1}",
        "The test sends one fixed sentence, nothing from your screen.": "확인할 때는 정해진 문장 하나만 보내며, 화면의 내용은 보내지 않습니다.",
        "Trying the key…": "키 확인 중…",
        "The key works: “{1}”. Claude is on.": "키가 작동합니다: “{1}”. Claude를 켰습니다.",
        "Claude is on.": "Claude를 켰습니다.",
        "Your key": "내 키",
        "Change…": "변경…",
        "Change your Claude key": "Claude 키 변경",
        "Remove and Turn Off…": "제거하고 끄기…",
        "Remove and Turn Off": "제거하고 끄기",
        "Sent this month": "이번 달 전송량",
        "{1} The cost is estimated from the list prices. Set a spending limit in the Claude Console to be safe. A live area is never sent.":
            "{1} 비용은 정가를 기준으로 계산한 추정치입니다. 안전하게 사용하려면 Claude Console에서 지출 한도를 설정하세요. 실시간 영역은 전송되지 않습니다.",
        "Remove your Claude key and turn the cloud engine off?": "Claude 키를 제거하고 클라우드 엔진을 끄시겠습니까?",
        "The key is deleted from this Mac. It stays valid until you delete it in the Claude Console.": "키가 이 Mac에서 삭제됩니다. Claude Console에서 삭제하기 전까지 키는 계속 유효합니다.",
        "Use Claude Opus 5.6?": "Claude Opus 5.6을 사용하시겠습니까?",
        "Use Opus 5.6": "Opus 5.6 사용",
        "With this model, Anthropic keeps the text you send for up to 30 days. This can’t be turned off. It also costs about 40 times as much as Haiku 5.5.":
            "이 모델을 사용하면 사용자가 보낸 텍스트를 Anthropic이 최대 30일 동안 보관하며, 보관하지 않도록 설정할 수 없습니다. 비용도 Haiku 5.5의 약 40배입니다.",
        "Always": "항상",
        "Password managers": "암호 관리 앱",
        "1Password, Apple Passwords, Bitwarden and others": "1Password, Apple 암호, Bitwarden 등",
        "Add an App…": "앱 추가…",
        "Other…": "기타…",
        "Never sent to the cloud": "클라우드로 보내지 않는 앱",
        "When a window of one of these apps is in the area, even behind another one, all of it is translated on this Mac. So is an area with a notification or a widget in it.":
            "영역 안에 이 앱의 윈도우가 있으면, 다른 윈도우 뒤에 있더라도 전체를 이 Mac에서 번역합니다. 알림이나 위젯이 있는 영역도 마찬가지입니다.",
        "Anthropic keeps text sent to Claude Opus 5.6 for up to 30 days.": "Anthropic은 Claude Opus 5.6으로 보낸 텍스트를 최대 30일 동안 보관합니다.",
        "Count on Anthropic keeping the text for up to 30 days, unless your organisation has a special agreement.":
            "조직이 특별 계약을 맺지 않았다면 Anthropic이 텍스트를 최대 30일 동안 보관한다고 생각하세요.",
        "Nothing yet": "아직 없음",
        "less than $0.01": "$0.01 미만",
        "about {1}": "약 {1}",
        "1 request, {1} characters, {2}": "요청 1회, {1}자, {2}",
        "{1} requests, {2} characters, {3}": "요청 {1}회, {2}자, {3}",
        "Allow sending text from {1}": "{1}의 텍스트 전송 허용",
        "The key couldn’t be removed from your keychain. Open Keychain Access and delete “Overgloss: Claude API key”.":
            "키체인에서 키를 제거할 수 없습니다. 키체인 접근을 열고 ‘Overgloss: Claude API key’를 삭제하세요.",
        "Paste your key here first.": "먼저 여기에 키를 붙여넣으세요.",
        "This isn’t a Claude API key. It starts with sk-ant-.": "Claude API 키가 아닙니다. 키는 sk-ant-로 시작합니다.",
        "This is an admin key. Create an ordinary API key instead.": "관리자 키입니다. 대신 일반 API 키를 만드세요.",

        // What can go wrong
        "Open Settings": "설정 열기",
        "Change Target": "번역 결과 언어 변경",
        "Choose Language": "언어 선택",
        "Change": "변경",
        "Use the Smaller Model": "더 작은 모델 사용",
        "Add a Language": "언어 추가",
        "Translate on This Mac": "이 Mac에서 번역",
        "Use Haiku 5.5": "Haiku 5.5 사용",
        "Overgloss needs Screen Recording to read this area.": "이 영역을 읽으려면 화면 기록 권한이 필요합니다.",
        "There’s no open window to translate.": "번역할 수 있는 열린 윈도우가 없습니다.",
        "The screen couldn’t be captured.": "화면을 캡처할 수 없습니다.",
        "This content is protected and can’t be captured.": "보호된 콘텐츠라서 캡처할 수 없습니다.",
        "No text found here.": "여기에서 텍스트를 찾을 수 없습니다.",
        "There’s nothing to translate here.": "여기에는 번역할 내용이 없습니다.",
        "Overgloss couldn’t read this area.": "이 영역을 읽을 수 없습니다.",
        "This is already in {1}.": "이미 {1}입니다.",
        "Overgloss couldn’t tell which language this is.": "어떤 언어인지 알 수 없습니다.",
        "{1} can’t be translated into {2} yet.": "아직 {1}(을/를) {2}(으로/로) 번역할 수 없습니다.",
        "This text can’t be translated into {1} yet.": "아직 이 텍스트를 {1}(으로/로) 번역할 수 없습니다.",
        "{1} to {2} isn’t downloaded yet.": "{1}(을/를) {2}(으로/로) 번역하는 데 필요한 언어가 아직 다운로드되지 않았습니다.",
        "You chose never to translate this app.": "이 앱은 번역하지 않도록 설정했습니다.",
        "{1} needs the AI model ({2}).": "{1} 번역에는 AI 모델({2})이 필요합니다.",
        "Not enough free memory for this AI model.": "이 AI 모델을 사용하기에는 메모리가 부족합니다.",
        "Not enough free memory. Close some apps and try again.": "메모리가 부족합니다. 앱을 몇 개 닫고 다시 시도하세요.",
        "To read {1}, Overgloss needs a small download ({2}).": "{1}(을/를) 읽으려면 작은 파일({2})을 다운로드해야 합니다.",
        "This text is in a language Overgloss isn’t set up to read.": "아직 읽도록 설정하지 않은 언어의 텍스트입니다.",
        "The translation failed.": "번역하지 못했습니다.",
        "The translation came back damaged, so the original is shown.": "번역 결과가 손상되어 원문을 표시합니다.",
        "Cancelled.": "취소했습니다.",
        "This Mac has no voice for {1}. To look for one, open System Settings, Accessibility, Read & Speak, and click ⓘ next to “System voice”.":
            "이 Mac에는 {1} 음성이 없습니다. 음성을 찾으려면 시스템 설정에서 손쉬운 사용, 읽기 및 말하기를 열고 ‘시스템 음성’ 옆의 ⓘ를 클릭하세요.",
        "Overgloss can’t tell which language this is, so it can’t read it aloud.": "어떤 언어인지 알 수 없어서 소리 내어 읽을 수 없습니다.",
        "There’s nothing to read aloud.": "소리 내어 읽을 내용이 없습니다.",
        "You’re offline, so Claude can’t be reached.": "인터넷에 연결되어 있지 않아 Claude를 사용할 수 없습니다.",
        "There’s no Claude key on this Mac.": "이 Mac에 Claude 키가 없습니다.",
        "macOS didn’t let Overgloss read your Claude key. Try again and choose Allow, or enter the key again.":
            "macOS가 Claude 키를 읽도록 허용하지 않았습니다. 다시 시도하여 허용을 선택하거나 키를 다시 입력하세요.",
        "The key works, but it couldn’t be saved in your keychain. Unlock the login keychain in Keychain Access, then try again.":
            "키는 작동하지만 키체인에 저장할 수 없습니다. 키체인 접근에서 로그인 키체인의 잠금을 해제한 다음 다시 시도하세요.",
        "Your Claude key was rejected. It may have been deleted or have expired.": "Claude 키가 거부되었습니다. 삭제되었거나 만료되었을 수 있습니다.",
        "Your Claude key isn’t allowed to do this. Check its rights in the Claude Console.": "이 Claude 키에는 권한이 없습니다. Claude Console에서 권한을 확인하세요.",
        "Your Claude key can’t use {1}.": "이 Claude 키로는 {1}(을/를) 사용할 수 없습니다.",
        "Anthropic didn’t accept this. With zero data retention, {1} isn’t available, but {2} is. It can also be a key that isn’t for one workspace, or a spending limit you set in the Claude Console.":
            "Anthropic이 요청을 받아들이지 않았습니다. 데이터를 보관하지 않는 설정에서는 {1}(을/를) 사용할 수 없지만 {2}(은/는) 사용할 수 있습니다. 하나의 워크스페이스용 키가 아니거나 Claude Console에서 설정한 지출 한도 때문일 수도 있습니다.",
        "Anthropic didn’t accept this. Use a key made for one workspace, and check the spending limits in the Claude Console.":
            "Anthropic이 요청을 받아들이지 않았습니다. 하나의 워크스페이스용으로 만든 키를 사용하고, Claude Console에서 지출 한도를 확인하세요.",
        "Your Claude account has no credit left, or a payment failed. Check Billing in the Claude Console.": "Claude 계정에 남은 크레딧이 없거나 결제에 실패했습니다. Claude Console의 Billing을 확인하세요.",
        "Your Claude account has reached its spending limit. You can change it in the Claude Console.": "Claude 계정이 지출 한도에 도달했습니다. Claude Console에서 바꿀 수 있습니다.",
        "Too many requests to Claude. Try again in {1}.": "Claude에 요청이 너무 많습니다. {1} 후에 다시 시도하세요.",
        "{1} s": "{1}초",
        "{1} minutes": "{1}분",
        "Too many requests to Claude. Try again in a minute.": "Claude에 요청이 너무 많습니다. 1분 후 다시 시도하세요.",
        "Claude is very busy right now. Try again in a minute.": "지금 Claude를 사용하는 사람이 많습니다. 1분 후 다시 시도하세요.",
        "Claude has a problem right now. Try again in a minute.": "지금 Claude에 문제가 있습니다. 1분 후 다시 시도하세요.",
        "Claude took too long to answer.": "Claude의 응답이 너무 오래 걸렸습니다.",
        "Claude declined to translate this text.": "Claude가 이 텍스트의 번역을 거절했습니다.",
        "Claude’s answer was cut off. Choose a smaller area.": "Claude의 응답이 중간에 끊겼습니다. 더 작은 영역을 선택하세요.",
        "A part of Claude’s answer looked wrong, so the original is shown.": "Claude의 응답 일부가 잘못된 것으로 보여 원문을 표시합니다.",
        "This is too much text for one request (more than {1} characters). Nothing was sent. Choose a smaller area.":
            "한 번에 요청하기에는 텍스트가 너무 많습니다({1}자 초과). 아무것도 전송되지 않았습니다. 더 작은 영역을 선택하세요.",
        "The cloud settings changed, so this wasn’t sent.": "클라우드 설정이 바뀌어 전송하지 않았습니다.",
        "The cloud settings changed, so this was stopped. Text that was already sent can’t be called back.":
            "클라우드 설정이 바뀌어 중단했습니다. 이미 전송된 텍스트는 되돌릴 수 없습니다.",
    ]

    // MARK: - Particles

    struct Particle {
        /// After a consonant, and after a vowel: 을 and 를.
        let closed: String, open: String
        /// Where the text goes on.
        let end: Substring.Index

        func after(_ value: String) -> String {
            // Quotes are not spoken, nor is what stands in brackets at the end: 영어(영국)를.
            let value = Self.spoken(value)
            guard let last = value.last(where: { $0.isLetter || $0.isNumber }), let scalar = last.unicodeScalars.first else { return both }
            switch scalar.value {
            case 0xAC00...0xD7A3:
                let final = (scalar.value - 0xAC00) % 28
                // 말로, not 말으로.
                return final == 0 || (final == 8 && closed == "으로") ? open : closed
            case 0x30...0x39:
                // 영 일 이 삼 사 오 육 칠 팔 구
                if closed == "으로", "178".contains(last) { return open }
                return "013678".contains(last) ? closed : open
            case 0x41...0x5A where isSpelledOut(value, last):
                // 엘 엠 엔 알. The first and the last end like 말.
                if closed == "으로", "LR".contains(last) { return open }
                return "LMNR".contains(last) ? closed : open
            // How an English name sounds is anybody's guess, so both, as Korean software usually writes it.
            default: return both
            }
        }

        private static func spoken(_ value: String) -> String {
            // The names of files and apps can come with their letters taken apart.
            let whole = value.precomposedStringWithCanonicalMapping
            guard whole.last == ")", let open = whole.lastIndex(of: "("), whole[..<open].contains(where: { $0.isLetter || $0.isNumber })
            else { return whole }
            return String(whole[..<open])
        }

        private var both: String { closed == "으로" ? "(으)로" : "\(closed)(\(open))" }

        /// A capital letter alone, as in 1.8B.
        private func isSpelledOut(_ value: String, _ last: Character) -> Bool {
            guard let place = value.lastIndex(of: last), place > value.startIndex else { return true }
            return !value[value.index(before: place)].isLetter
        }
    }

    private static let particles = [("을", "를"), ("이", "가"), ("은", "는"), ("과", "와"), ("으로", "로")]

    static func particle(at text: Substring) -> Particle? {
        for (closed, open) in particles {
            let written = "(\(closed)/\(open))"
            if text.hasPrefix(written) { return Particle(closed: closed, open: open, end: text.index(text.startIndex, offsetBy: written.count)) }
        }
        return nil
    }
}
