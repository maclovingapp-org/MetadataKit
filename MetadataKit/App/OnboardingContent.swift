import MaclovingOnboarding
import SwiftUI

/// First-run pages, built with the shared MaclovingOnboarding template. Three pages, one job each.
enum OnboardingContent {
    @MainActor @OnboardingBuilder
    static func pages() -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Metadata Kit",
            message: "Fix the dates on photos and videos in batches: the date they were taken, their time zone, "
                + "location and the dates Finder shows.",
            items: [
                OnboardingItem(symbol: "photo.on.rectangle", title: "Photos, RAW and video",
                               detail: "JPEG, HEIC, PNG, DNG, CR3, NEF, ARW, MOV, MP4 and more."),
                OnboardingItem(symbol: "eye", title: "See it before it happens",
                               detail: "Every file shows its new date before anything is written."),
                OnboardingItem(symbol: "arrow.uturn.backward", title: "Undo any batch",
                               detail: "Originals are kept, so History can put them back."),
            ]
        )
        OnboardingPage.features(
            title: "How It Works",
            message: nil,
            symbol: OnboardingSymbol("list.bullet"),
            items: [
                OnboardingItem(symbol: "plus.rectangle.on.folder", title: "Add files or folders",
                               detail: "Drop them on the window, or choose Edit Dates in Metadata Kit from Finder’s Services menu."),
                OnboardingItem(symbol: "slider.horizontal.3", title: "Choose a change",
                               detail: "Shift a camera clock, set a date, number scans in order, read dates from file names, "
                                   + "or copy Date Taken into the Finder dates."),
                OnboardingItem(symbol: "checkmark.circle", title: "Apply",
                               detail: "Works on the selected files, or on everything in the list when nothing is selected."),
            ]
        )
        OnboardingPage.choices(
            title: "When Writing Dates",
            message: "You can change these later in Settings.",
            symbol: OnboardingSymbol("square.and.pencil", tint: .gray),
            toggles: [
                OnboardingToggle("Update XMP and IPTC dates", detail: "Keeps the copies Lightroom and Bridge read in step.",
                                 isOn: Bindable(AppSettings.shared).updateXMPAndIPTC),
                OnboardingToggle("Update XMP sidecars of RAW files", detail: "The .xmp files next to RAW photos.",
                                 isOn: Bindable(AppSettings.shared).updateSidecars),
                OnboardingToggle("Keep originals for undo", detail: "Stored in History for 30 days.",
                                 isOn: Bindable(AppSettings.shared).keepBackups),
            ]
        )
        OnboardingPage.done(
            title: "Ready",
            message: "Drop a folder of photos on the window to start.",
            items: [
                OnboardingItem(symbol: "exclamationmark.triangle", title: "Needs Attention",
                               detail: "Lists files with no Date Taken, or with copies that disagree."),
                OnboardingItem(symbol: "terminal", title: "Command line",
                               detail: "Install metadatakit from Settings › Command Line."),
            ],
            finishTitle: "Start"
        )
    }
}
