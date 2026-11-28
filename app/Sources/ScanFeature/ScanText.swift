import Foundation
import MFCCore
import SwiftUI

enum ScanText {
    nonisolated(unsafe) static var bundle: Bundle = .main

    static func string(_ key: ScanKey, _ arguments: String...) -> String {
        format(key, arguments)
    }

    static func format(_ key: ScanKey, _ arguments: [String]) -> String {
        let template = bundle.localizedString(forKey: key.rawValue, value: key.rawValue, table: "Scan")
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }

    static func profileName(_ profile: ScanProfile) -> String {
        guard let nameKey = profile.nameKey else { return profile.name }
        let localized = bundle.localizedString(forKey: nameKey, value: nameKey, table: "Common")
        if localized != nameKey { return localized }
        let main = Bundle.main.localizedString(forKey: nameKey, value: nameKey, table: "Common")
        return main == nameKey ? profile.name : main
    }

    static func key(for failure: ScanFailure) -> ScanKey {
        switch failure {
        case .unreachable: .errorUnreachable
        case .busy: .errorBusy
        case .feederEmpty: .errorFeederEmpty
        case .jamOrCoverOpen: .errorJam
        case .invalidTicket: .errorInvalidTicket
        case .cancelled: .errorCancelled
        case .server: .errorServer
        }
    }

    static func message(for failure: ScanFailure) -> String {
        if case .server(let status) = failure {
            return string(.errorServer, String(status))
        }
        return string(key(for: failure))
    }

    static func key(for source: ScanSource) -> ScanKey {
        source == .platen ? .sourcePlaten : .sourceFeeder
    }

    static func key(for color: ScanColor) -> ScanKey {
        switch color {
        case .color: .colorColor
        case .gray: .colorGray
        case .lineart: .colorLineart
        }
    }

    static func key(for paper: PaperSize) -> ScanKey {
        switch paper {
        case .a4: .paperA4
        case .a5: .paperA5
        case .letter: .paperLetter
        case .fullBed: .paperFullBed
        }
    }

    static func key(for format: OutputFormat) -> ScanKey {
        switch format {
        case .pdf: .formatPdf
        case .jpeg: .formatJpeg
        case .png: .formatPng
        case .tiff: .formatTiff
        }
    }
}

@MainActor
func t(_ key: ScanKey) -> Text {
    Text(LocalizedStringKey(key.rawValue), tableName: "Scan", bundle: ScanText.bundle)
}

@MainActor
func tf(_ key: ScanKey, _ arguments: String...) -> Text {
    Text(verbatim: ScanText.format(key, arguments))
}

enum ScanKey: String, CaseIterable, Sendable {
    case actionScan = "action.scan"
    case actionPreview = "action.preview"
    case actionCancel = "action.cancel"
    case actionSave = "action.save"
    case actionSaveConfirm = "action.saveConfirm"
    case actionReveal = "action.reveal"
    case actionOpen = "action.open"
    case actionRotate = "action.rotate"
    case actionDelete = "action.delete"
    case actionMoveEarlier = "action.moveEarlier"
    case actionMoveLater = "action.moveLater"
    case actionDone = "action.done"
    case actionDismiss = "action.dismiss"
    case actionRetry = "action.retry"
    case actionChooseFolder = "action.chooseFolder"
    case actionNewProfile = "action.newProfile"
    case actionEditProfile = "action.editProfile"
    case actionDeleteProfile = "action.deleteProfile"
    case actionResetProfile = "action.resetProfile"
    case actionClearSelection = "action.clearSelection"
    case sectionProfile = "section.profile"
    case sectionScan = "section.scan"
    case sectionAdjustments = "section.adjustments"
    case sectionOutput = "section.output"
    case fieldName = "field.name"
    case fieldSource = "field.source"
    case sourcePlaten = "source.platen"
    case sourceFeeder = "source.feeder"
    case fieldColor = "field.color"
    case colorColor = "color.color"
    case colorGray = "color.gray"
    case colorLineart = "color.lineart"
    case fieldResolution = "field.resolution"
    case resolutionValue = "resolution.value"
    case fieldPaper = "field.paper"
    case paperA4 = "paper.a4"
    case paperA5 = "paper.a5"
    case paperLetter = "paper.letter"
    case paperFullBed = "paper.fullBed"
    case fieldBrightness = "field.brightness"
    case fieldContrast = "field.contrast"
    case fieldBlackWhite = "field.blackWhite"
    case fieldThreshold = "field.threshold"
    case fieldFormat = "field.format"
    case formatPdf = "format.pdf"
    case formatJpeg = "format.jpeg"
    case formatPng = "format.png"
    case formatTiff = "format.tiff"
    case fieldSearchable = "field.searchable"
    case fieldNameTemplate = "field.nameTemplate"
    case fieldNameTemplateHint = "field.nameTemplateHint"
    case fieldDestination = "field.destination"
    case fieldRegion = "field.region"
    case regionValue = "region.value"
    case folderDefault = "folder.default"
    case pagesTitle = "pages.title"
    case pagesCount = "pages.count"
    case pagesEmpty = "pages.empty"
    case pagesPageLabel = "pages.pageLabel"
    case viewPreview = "view.preview"
    case viewPage = "view.page"
    case emptyTitle = "empty.title"
    case emptyPlaten = "empty.platen"
    case emptyFeeder = "empty.feeder"
    case previewHint = "preview.hint"
    case previewNone = "preview.none"
    case previewSelection = "preview.selection"
    case statusConnecting = "status.connecting"
    case statusReady = "status.ready"
    case statusScanning = "status.scanning"
    case statusPreviewing = "status.previewing"
    case statusSaving = "status.saving"
    case progressPage = "progress.page"
    case scannerModel = "scanner.model"
    case saveTitle = "save.title"
    case saveFileName = "save.fileName"
    case savePreview = "save.preview"
    case saveDestination = "save.destination"
    case saveDone = "save.done"
    case saveDoneMultiple = "save.doneMultiple"
    case saveFailed = "save.failed"
    case errorTitle = "error.title"
    case errorUnreachable = "error.unreachable"
    case errorBusy = "error.busy"
    case errorFeederEmpty = "error.feederEmpty"
    case errorJam = "error.jam"
    case errorInvalidTicket = "error.invalidTicket"
    case errorCancelled = "error.cancelled"
    case errorServer = "error.server"
    case errorGeneric = "error.generic"
    case editorNew = "editor.new"
    case editorEdit = "editor.edit"
    case editorBuiltin = "editor.builtin"
    case fieldAutoCrop = "field.autoCrop"
    case fieldDeskew = "field.deskew"
    case fieldSkipBlank = "field.skipBlank"
    case skippedTitle = "skipped.title"
    case actionRestoreSkipped = "action.restoreSkipped"
    case actionCopy = "action.copy"
    case actionCopyConfirm = "action.copyConfirm"
    case copyTitle = "copy.title"
    case copyCopies = "copy.copies"
    case copyLighten = "copy.lighten"
    case copyPercent = "copy.percent"
    case copySummary = "copy.summary"
    case copyOnePage = "copy.onePage"
    case copyAllSheets = "copy.allSheets"
    case copyHint = "copy.hint"
    case copyUnavailable = "copy.unavailable"
    case statusCopying = "status.copying"
    case copySent = "copy.sent"
    case openpanelMessage = "openpanel.message"
}
