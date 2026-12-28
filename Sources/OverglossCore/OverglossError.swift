import Foundation

/// Everything that can go wrong, with words for the user and a code for the log.
///
/// Cases for downloads, local AI, cloud engines and so on are added with those features.
/// None of them carries screen text or an underlying error's description, which can contain it.
public enum OverglossError: Error, Sendable, Equatable {
    case permissionMissing
    case captureFailed
    /// Nothing but the desktop is open.
    case noWindow
    case protectedContent
    case noText
    /// Only numbers, addresses or symbols.
    case nothingToTranslate
    case readingFailed
    case alreadyInTarget(LanguageTag)
    case unknownSource
    case unsupportedPair(from: LanguageTag?, to: LanguageTag)
    case pairNotDownloaded(from: LanguageTag, to: LanguageTag)
    /// The user said never to translate this app.
    case appExcluded
    /// The local AI could do it, once its model is here. `bytes` is the size of the suggested one.
    case aiModelMissing(from: LanguageTag?, to: LanguageTag, bytes: Int64)
    /// The Mac has too little free memory for the model in use.
    case lowMemory(canUseSmallerModel: Bool)
    /// The language is ticked, but the data for reading it isn't here.
    case readingDataMissing(LanguageTag, bytes: Int64)
    /// There are lines of text, in none of the languages that can be read now.
    case unreadText
    case engineFailed
    case badResponse
    case cancelled
    case cloud(CloudProblem)

    /// What the button next to the message does.
    public enum Action: Sendable, Equatable {
        case openPermissionSettings
        case tryAgain
        case changeTarget
        case chooseSource
        case download(from: LanguageTag, to: LanguageTag)
        case openAppRules
        case downloadModel
        case useSmallerModel
        case downloadReadingData(LanguageTag)
        /// Tick another language to read.
        case addLanguage
        /// This capture, with the Mac's own engines instead of the cloud.
        case translateOnThisMac
        case openCloudSettings
        case useCheaperCloudModel

        public var title: String {
            switch self {
            case .openPermissionSettings: tr("Open Settings")
            case .tryAgain: tr("Try Again")
            case .changeTarget: tr("Change Target")
            case .chooseSource: tr("Choose Language")
            case .download, .downloadModel, .downloadReadingData: tr("Download…")
            case .openAppRules: tr("Change")
            case .useSmallerModel: tr("Use the Smaller Model")
            case .addLanguage: tr("Add a Language")
            case .translateOnThisMac: tr("Translate on This Mac")
            case .openCloudSettings: tr("Open Settings")
            case .useCheaperCloudModel: tr("Use Haiku 5.5")
            }
        }
    }

    public var userMessage: String {
        switch self {
        case .permissionMissing: tr("Overgloss needs Screen Recording to read this area.")
        case .noWindow: tr("There’s no open window to translate.")
        case .captureFailed: tr("The screen couldn’t be captured.")
        case .protectedContent: tr("This content is protected and can’t be captured.")
        case .noText: tr("No text found here.")
        case .nothingToTranslate: tr("There’s nothing to translate here.")
        case .readingFailed: tr("Overgloss couldn’t read this area.")
        case .alreadyInTarget(let language): tr("This is already in \(language.displayName()).")
        case .unknownSource: tr("Overgloss couldn’t tell which language this is.")
        case .unsupportedPair(let from, let to):
            if let from {
                tr("\(from.displayName()) can’t be translated into \(to.displayName()) yet.")
            } else {
                tr("This text can’t be translated into \(to.displayName()) yet.")
            }
        case .pairNotDownloaded(let from, let to):
            tr("\(from.displayName()) to \(to.displayName()) isn’t downloaded yet.")
        case .appExcluded: tr("You chose never to translate this app.")
        case .aiModelMissing(let from, let to, let bytes):
            tr("\(from.map { tr("\($0.displayName()) to \(to.displayName())") } ?? to.displayName()) needs the AI model (\(ByteText.short(bytes))).")
        case .lowMemory(let canUseSmallerModel):
            canUseSmallerModel ? tr("Not enough free memory for this AI model.") : tr("Not enough free memory. Close some apps and try again.")
        case .readingDataMissing(let language, let bytes):
            tr("To read \(language.displayName()), Overgloss needs a small download (\(ByteText.short(bytes))).")
        case .unreadText: tr("This text is in a language Overgloss isn’t set up to read.")
        case .engineFailed: tr("The translation failed.")
        case .badResponse: tr("The translation came back damaged, so the original is shown.")
        case .cancelled: tr("Cancelled.")
        case .cloud(let problem): problem.userMessage
        }
    }

    public var suggestedAction: Action? {
        switch self {
        case .permissionMissing: .openPermissionSettings
        case .captureFailed, .noWindow, .noText, .nothingToTranslate, .readingFailed, .engineFailed, .badResponse: .tryAgain
        case .protectedContent, .cancelled: nil
        case .alreadyInTarget, .unsupportedPair: .changeTarget
        case .unknownSource: .chooseSource
        case .pairNotDownloaded(let from, let to): .download(from: from, to: to)
        case .appExcluded: .openAppRules
        case .aiModelMissing: .downloadModel
        case .readingDataMissing(let language, _): .downloadReadingData(language)
        case .unreadText: .addLanguage
        case .lowMemory(let canUseSmallerModel): canUseSmallerModel ? .useSmallerModel : .tryAgain
        case .cloud(let problem): problem.suggestedAction
        }
    }

    /// Something has to be downloaded first. Another engine may be able to do it right away.
    public var isAboutDownload: Bool {
        switch self {
        case .pairNotDownloaded, .aiModelMissing: true
        default: false
        }
    }

    public var logCode: String {
        switch self {
        case .permissionMissing: "permission.missing"
        case .captureFailed: "capture.failed"
        case .noWindow: "capture.nowindow"
        case .protectedContent: "capture.protected"
        case .noText: "ocr.empty"
        case .nothingToTranslate: "ocr.nothing"
        case .readingFailed: "ocr.failed"
        case .alreadyInTarget: "language.same"
        case .unknownSource: "language.unknown"
        case .unsupportedPair: "route.unsupported"
        case .pairNotDownloaded: "route.download"
        case .appExcluded: "app.excluded"
        case .aiModelMissing: "route.model"
        case .lowMemory: "engine.memory"
        case .readingDataMissing: "ocr.data"
        case .unreadText: "ocr.unread"
        case .engineFailed: "engine.failed"
        case .badResponse: "engine.response"
        case .cancelled: "job.cancelled"
        case .cloud(let problem): problem.logCode
        }
    }

    /// Wraps any error without keeping its description.
    public static func wrapping(_ error: any Error, as fallback: OverglossError) -> OverglossError {
        if let known = error as? OverglossError { return known }
        return error is CancellationError ? .cancelled : fallback
    }
}
