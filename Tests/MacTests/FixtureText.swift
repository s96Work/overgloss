import OverglossCore

/// Interface text we wrote ourselves, for reading tests. Never paste strings from other apps here.
enum FixtureText {
    /// Korean comes first, with the mix of English, numbers and dates that Korean apps have.
    static let koreanUI = [
        "파일을 저장할 수 없습니다", "새 폴더 만들기", "설정", "취소", "확인", "다시 시도", "저장 안 함",
        "변경한 내용을 저장할까요?", "인터넷에 연결되어 있지 않습니다", "비밀번호를 입력하세요", "로그인 상태 유지",
        "계정을 삭제하면 되돌릴 수 없습니다", "Wi-Fi 네트워크 선택", "Bluetooth 기기 추가", "PDF로 내보내기",
        "Mac을 다시 시작해야 합니다", "사용 가능한 공간 128.5GB", "2026년 12월 22일 화요일", "오후 3시 45분에 알림",
        "읽지 않은 메시지 27개", "버전 4.2.1 업데이트", "총 금액 1,540원", "다운로드 완료", "휴지통 비우기",
        "화면 밝기 자동 조절", "글자 크게 보기", "모든 창 닫기", "검색 결과 없음", "이메일 주소가 올바르지 않습니다",
        "프린터를 찾을 수 없습니다", "USB 저장 장치를 연결하세요", "배터리 잔량 20%", "공유 링크 복사", "이름 순으로 정렬",
        "최근에 사용한 항목", "개인 정보 보호", "알림을 허용하시겠습니까?", "Google 계정으로 로그인", "HTML 파일 열기",
        "선택한 항목 3개를 삭제할까요?",
    ]

    static let koreanParagraph = [
        "이 기능을 켜면 화면에 보이는 글자를 바로 번역할 수",
        "있습니다. 번역은 모두 이 기기에서 이루어지며 어떤",
        "내용도 외부로 전송되지 않습니다. 언어를 처음 사용할",
        "때는 필요한 파일을 한 번 내려받아야 합니다.",
    ]

    static let englishUI = [
        "The file could not be saved", "New Folder", "Settings", "Cancel", "Try Again", "Don’t Save",
        "Do you want to save the changes?", "You are not connected to the internet", "Enter your password",
        "Stay signed in", "Deleting your account cannot be undone", "Choose a Wi-Fi network", "Export as PDF",
        "Your Mac needs to restart", "128.5 GB available", "Tuesday, December 22, 2026", "Remind me at 3:45 PM",
        "27 unread messages", "Update to version 4.2.1", "Total $1,540.00", "Download complete", "Empty Trash",
        "Adjust brightness automatically", "Close all windows", "No results found", "Printer not found",
        "Battery at 20%", "Copy share link", "Sort by name", "Delete the 3 selected items?",
    ]

    static let englishParagraph = [
        "When this is on, you can translate the text on your screen",
        "right away. All of the work happens on this device, and",
        "nothing is ever sent anywhere else. The first time you use",
        "a language, some files have to be downloaded once.",
    ]

    static let others: [(language: String, lines: [String])] = [
        ("ja", [
            "ファイルを保存できませんでした", "新しいフォルダを作成", "設定", "キャンセル", "もう一度試す", "変更内容を保存しますか？",
            "インターネットに接続されていません", "パスワードを入力してください", "Macを再起動する必要があります", "空き容量 128.5GB",
            "2026年12月22日 火曜日", "未読メッセージ 27件", "ゴミ箱を空にする", "すべてのウインドウを閉じる",
        ]),
        ("zh-Hans", [
            "无法保存文件", "新建文件夹", "设置", "取消", "重试", "要保存更改吗？", "您尚未连接到互联网", "请输入密码",
            "需要重新启动您的电脑", "可用空间 128.5 GB", "2026年12月22日 星期二", "27 条未读消息", "清空废纸篓", "关闭所有窗口",
        ]),
        ("de", [
            "Die Datei konnte nicht gesichert werden", "Neuer Ordner", "Einstellungen", "Abbrechen", "Erneut versuchen",
            "Möchtest du die Änderungen sichern?", "Du bist nicht mit dem Internet verbunden", "Passwort eingeben",
            "128,5 GB verfügbar", "27 ungelesene Nachrichten", "Papierkorb leeren", "Alle Fenster schließen",
        ]),
        ("fr", [
            "Impossible d’enregistrer le fichier", "Nouveau dossier", "Réglages", "Annuler", "Réessayer",
            "Voulez-vous enregistrer les modifications ?", "Vous n’êtes pas connecté à Internet",
            "Saisissez votre mot de passe", "128,5 Go disponibles", "27 messages non lus", "Vider la corbeille",
        ]),
        ("es", [
            "No se pudo guardar el archivo", "Nueva carpeta", "Ajustes", "Cancelar", "Volver a intentarlo",
            "¿Quieres guardar los cambios?", "No estás conectado a Internet", "Escribe tu contraseña",
            "128,5 GB disponibles", "27 mensajes sin leer", "Vaciar la papelera", "Cerrar todas las ventanas",
        ]),
        ("ru", [
            "Не удалось сохранить файл", "Новая папка", "Настройки", "Отменить", "Повторить попытку",
            "Сохранить изменения?", "Нет подключения к интернету", "Введите пароль", "Доступно 128,5 ГБ",
            "27 непрочитанных сообщений", "Очистить корзину", "Закрыть все окна",
        ]),
        ("ar", [
            "تعذر حفظ الملف", "مجلد جديد", "الإعدادات", "إلغاء", "إعادة المحاولة", "هل تريد حفظ التغييرات؟",
            "لا يوجد اتصال بالإنترنت", "أدخل كلمة المرور", "إفراغ سلة المهملات", "إغلاق كل النوافذ",
        ]),
        ("th", [
            "ไม่สามารถบันทึกไฟล์ได้", "โฟลเดอร์ใหม่", "การตั้งค่า", "ยกเลิก", "ลองอีกครั้ง", "คุณต้องการบันทึกการเปลี่ยนแปลงหรือไม่",
            "คุณไม่ได้เชื่อมต่ออินเทอร์เน็ต", "ป้อนรหัสผ่านของคุณ", "ข้อความที่ยังไม่ได้อ่าน", "ปิดหน้าต่างทั้งหมด",
        ]),
    ]
}
