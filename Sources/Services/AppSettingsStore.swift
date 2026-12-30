import SwiftUI
import Combine

// MARK: - App Language Preference

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case arabic = "ar"

    var id: String { rawValue }

    var displayLabel: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .english: return "English"
        case .arabic: return "العربية"
        }
    }

    var resolvedLanguageCode: String {
        switch self {
        case .english:
            return "en"
        case .arabic:
            return "ar"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("ar") ? "ar" : "en"
        }
    }
}

// MARK: - App Appearance Preference

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "system"
    case dark = "dark"
    case light = "light"

    var id: String { rawValue }

    var displayLabel: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon.stars.fill"
        case .light: return "sun.max.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

// MARK: - App Settings Store

@MainActor
final class AppSettingsStore: ObservableObject {
    @AppStorage("rm_app_language") var languageRawValue: String = AppLanguage.system.rawValue {
        willSet { objectWillChange.send() }
    }

    @AppStorage("rm_app_appearance") var appearanceRawValue: String = AppAppearance.system.rawValue {
        willSet { objectWillChange.send() }
    }

    var language: AppLanguage {
        get { AppLanguage(rawValue: languageRawValue) ?? .system }
        set { languageRawValue = newValue.rawValue }
    }

    var appearance: AppAppearance {
        get { AppAppearance(rawValue: appearanceRawValue) ?? .system }
        set { appearanceRawValue = newValue.rawValue }
    }

    var resolvedLocale: Locale {
        switch language {
        case .system:
            return Locale.autoupdatingCurrent
        case .english:
            return Locale(identifier: "en")
        case .arabic:
            return Locale(identifier: "ar")
        }
    }

    var isArabic: Bool {
        language.resolvedLanguageCode == "ar"
    }

    var layoutDirection: LayoutDirection {
        isArabic ? .rightToLeft : .leftToRight
    }

    var preferredColorScheme: ColorScheme? {
        appearance.colorScheme
    }
}

// MARK: - Technical LTR Guard Modifier

private struct TechnicalLTRModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.layoutDirection, .leftToRight)
    }
}

extension View {
    /// Forces Left-to-Right layout direction for technical identifiers (IP addresses, MAC addresses,
    /// API endpoints, ports, SSIDs, and QR payloads) so they never scramble in Arabic RTL.
    func ltrTechnical() -> some View {
        modifier(TechnicalLTRModifier())
    }
}
