import SwiftUI
import StoreKit
import AppIntents
import LinkaEntitlements
import LinkaModules
#if canImport(CoreLocation) && os(iOS)
import CoreLocation
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct SettingsView: View {
    @EnvironmentObject private var entitlements: StoreKitEntitlementProvider
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @State private var purchaseEntryPoint: PurchaseEntryPoint = .settings
    @State private var showPurchase = false
    @State private var showSubscriptionManagement = false
    @State private var showWiFiExplanation = false
    @State private var showAdvancedActions = false
    @AppStorage("appAppearance") private var appAppearance = "system"
    @AppStorage(LinkaLanguagePreference.storageKey) private var languagePreference = LinkaLanguagePreference.system.rawValue
    @AppStorage(LinkaWiFiPreferences.identificationEnabledKey) private var networkIdentificationEnabled = true
    @AppStorage(LinkaWiFiPreferences.advancedConfiguredKey) private var advancedWiFiConfigured = false
    @AppStorage(LinkaWiFiPreferences.advancedDiagnosticsEnabledKey) private var advancedWiFiEnabled = true

    var body: some View {
        Form {
            Section {
                Button(action: openSubscription) {
                    HStack {
                        LinkaPlusWordmarkView(height: 20)
                        Spacer()
                        Text(subscriptionStatusText)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.textSecondary.opacity(0.6))
                    }
                }
            }

            #if os(iOS)
            Section(LinkaCopy.value("settings.section.network")) {
                Button(action: openNetworkIdentification) {
                    settingsRow(title: LinkaCopy.value("settings.wifiIdentification.title"), value: networkIdentificationStatusText, systemImage: "wifi")
                }
                Button(action: openAdvancedWiFi) {
                    settingsRow(title: LinkaCopy.value("settings.advancedWiFi.title"), value: advancedWiFiStatusText, systemImage: "waveform.path.ecg")
                }
            }

            Section(LinkaCopy.value("settings.section.tools")) {
                NavigationLink(destination: RouterDiscoveryView()) {
                    Label(LinkaCopy.value("settings.routerAccess"), systemImage: "router")
                }
            }
            #endif

            Section(LinkaCopy.value("settings.section.preferences")) {
                Picker(LinkaCopy.value("settings.appearance.title"), selection: $appAppearance) {
                    Text(LinkaCopy.value("settings.appearance.system")).tag("system")
                    Text(LinkaCopy.value("settings.appearance.light")).tag("light")
                    Text(LinkaCopy.value("settings.appearance.dark")).tag("dark")
                }

                Picker(LinkaCopy.value("settings.language.title"), selection: $languagePreference) {
                    ForEach(LinkaLanguagePreference.allCases) { language in
                        Text(language.displayName).tag(language.rawValue)
                    }
                }
                .accessibilityHint(LinkaCopy.value("settings.language.hint"))
            }

            Section(LinkaCopy.value("settings.section.about")) {
                Link(destination: LinkaExternalLinks.about) {
                    Label(LinkaCopy.value("settings.about"), systemImage: "info.circle")
                }
                Link(destination: LinkaExternalLinks.howWeMeasure) {
                    Label(LinkaCopy.value("settings.howWeMeasure"), systemImage: "speedometer")
                }
                Link(destination: LinkaExternalLinks.privacy) {
                    Label(LinkaCopy.value("settings.privacy"), systemImage: "hand.raised")
                }
                Link(destination: LinkaExternalLinks.terms) {
                    Label(LinkaCopy.value("settings.terms"), systemImage: "doc.text")
                }
                Link(destination: LinkaExternalLinks.support) {
                    Label(LinkaCopy.value("settings.support"), systemImage: "questionmark.circle")
                }
                Button {
                    requestReview()
                } label: {
                    Label(LinkaCopy.value("settings.rate"), systemImage: "star")
                }
                Link(destination: LinkaExternalLinks.support) {
                    Label(LinkaCopy.value("settings.feedback"), systemImage: "text.bubble")
                }
            }

            #if DEBUG
            Section {
                Toggle(isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: StoreKitEntitlementProvider.forcePlusKey) },
                    set: { entitlements.setForcePlus($0) }
                )) {
                    Label(LinkaCopy.value("settings.debug.plus"), systemImage: "flask")
                }
                .tint(.brandAccentWarm)
            } header: {
                Text(LinkaCopy.value("settings.debug.title")).foregroundColor(.brandAccentWarm)
            } footer: {
                Text(LinkaCopy.value("settings.debug.footer"))
            }
            #endif

            Section {
                Text(LinkaCopy.format("settings.version", appVersion))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle(LinkaCopy.value("settings.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .sheet(isPresented: $showPurchase) { 
            PurchaseSheet(entryPoint: purchaseEntryPoint) {
                if purchaseEntryPoint == .advancedWiFi {
                    openAdvancedWiFi()
                } else if purchaseEntryPoint == .settings {
                    showSubscriptionManagement = true
                }
            }
        }
        .sheet(isPresented: $showSubscriptionManagement) { SubscriptionManagementSheet() }
        .task {
            await entitlements.refreshSnapshot()
            await entitlements.loadProduct()
        }
        .confirmationDialog(LinkaCopy.value("settings.wifiIdentification.title"), isPresented: $showWiFiExplanation, titleVisibility: .visible) {
            switch WiFiNetworkPermission.state(enabled: networkIdentificationEnabled) {
            case .permissionDenied:
                Button(LinkaCopy.value("settings.wifiIdentification.openSystemSettings")) {
                    networkIdentificationEnabled = true
                    WiFiNetworkPermission.openSystemSettings()
                }
            case .active:
                Button(LinkaCopy.value("settings.wifiIdentification.disable"), role: .destructive) {
                    networkIdentificationEnabled = false
                }
            case .disabledByUser, .permissionRequired:
                Button(LinkaCopy.value("settings.wifiIdentification.enable")) {
                    networkIdentificationEnabled = true
                    WiFiNetworkPermission.requestIdentification()
                }
            case .unavailable:
                EmptyView()
            }
            Button(LinkaCopy.value("common.cancel"), role: .cancel) {}
        } message: {
            Text(networkIdentificationMessage)
        }
        .confirmationDialog(LinkaCopy.value("settings.advancedWiFi.title"), isPresented: $showAdvancedActions, titleVisibility: .visible) {
            switch advancedWiFiState {
            case .requiresPlus:
                Button(LinkaCopy.value("settings.advancedWiFi.learnPlus")) {
                    purchaseEntryPoint = .advancedWiFi
                    showPurchase = true
                }
            case .needsConfiguration:
                Button(LinkaCopy.value("settings.advancedWiFi.addShortcut")) {
                    importAdvancedWiFiShortcut()
                    advancedWiFiEnabled = true
                }
            case .active:
                Button(LinkaCopy.value("settings.advancedWiFi.run")) { runAdvancedWiFiShortcut() }
                Button(LinkaCopy.value("settings.advancedWiFi.updateShortcut")) {
                    importAdvancedWiFiShortcut()
                }
                Button(LinkaCopy.value("settings.advancedWiFi.disable"), role: .destructive) { advancedWiFiEnabled = false }
            case .disabled:
                Button(LinkaCopy.value("settings.advancedWiFi.enable")) { advancedWiFiEnabled = true }
                Button(LinkaCopy.value("settings.advancedWiFi.updateShortcut")) {
                    importAdvancedWiFiShortcut()
                }
            }
            Button(LinkaCopy.value("common.cancel"), role: .cancel) {}
        } message: {
            Text(advancedWiFiMessage)
        }
    }

    private func settingsRow(title: String, value: String, systemImage: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
                .foregroundColor(.primary)
            Spacer()
            Text(value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.textSecondary.opacity(0.6))
        }
    }

    private var appVersion: String {
        LinkaAppVersion.displayString()
    }

    private var subscriptionStatusText: String {
        if entitlements.isRefreshingSnapshot { return LinkaCopy.value("settings.subscription.checking") }
        switch entitlements.snapshot.plan {
        case .free:
            return LinkaCopy.value("settings.subscription.learnPlus")
        case .plus:
            return entitlements.snapshot.status == .active ? LinkaCopy.value("settings.subscription.active") : LinkaCopy.value("settings.subscription.inactive")
        }
    }

    private var advancedWiFiState: LinkaAdvancedWiFiSettingsState {
        let decision = LinkaEntitlementPolicy.decision(for: .advancedWiFiDiagnostics, snapshot: entitlements.snapshot)
        return .state(
            hasEntitlement: decision.isGranted,
            configured: advancedWiFiConfigured,
            enabled: advancedWiFiEnabled
        )
    }

    private var advancedWiFiStatusText: String {
        switch advancedWiFiState {
        case .requiresPlus: return LinkaCopy.value("settings.advancedWiFi.status.requiresPlus")
        case .needsConfiguration: return LinkaCopy.value("settings.advancedWiFi.status.needsConfiguration")
        case .active: return LinkaCopy.value("settings.advancedWiFi.status.active")
        case .disabled: return LinkaCopy.value("settings.advancedWiFi.status.disabled")
        }
    }

    private var networkIdentificationStatusText: String {
        switch WiFiNetworkPermission.state(enabled: networkIdentificationEnabled) {
        case .active: return LinkaCopy.value("wifi.identification.active")
        case .disabledByUser: return LinkaCopy.value("wifi.identification.disabled")
        case .permissionRequired: return LinkaCopy.value("wifi.identification.permissionRequired")
        case .permissionDenied: return LinkaCopy.value("wifi.identification.permissionDenied")
        case .unavailable: return LinkaCopy.value("common.unavailable")
        }
    }

    private var networkIdentificationMessage: String {
        switch WiFiNetworkPermission.state(enabled: networkIdentificationEnabled) {
        case .active:
            return LinkaCopy.value("settings.wifiIdentification.message.active")
        case .disabledByUser, .permissionRequired:
            return LinkaCopy.value("settings.wifiIdentification.message.permissionRequired")
        case .permissionDenied:
            return LinkaCopy.value("settings.wifiIdentification.message.permissionDenied")
        case .unavailable:
            return LinkaCopy.value("settings.wifiIdentification.message.unavailable")
        }
    }

    private var advancedWiFiMessage: String {
        switch advancedWiFiState {
        case .requiresPlus:
            return LinkaCopy.value("settings.advancedWiFi.message.requiresPlus")
        case .needsConfiguration:
            return LinkaCopy.value("settings.advancedWiFi.message.needsConfiguration")
        case .active:
            return LinkaCopy.value("settings.advancedWiFi.message.active")
        case .disabled:
            return LinkaCopy.value("settings.advancedWiFi.message.disabled")
        }
    }

    private func openSubscription() {
        guard entitlements.snapshot.plan == .plus, entitlements.snapshot.status == .active else {
            purchaseEntryPoint = .settings; showPurchase = true; return
        }
        showSubscriptionManagement = true
    }

    private func openNetworkIdentification() {
        switch WiFiNetworkPermission.state(enabled: networkIdentificationEnabled) {
        case .active, .disabledByUser, .permissionRequired, .permissionDenied:
            showWiFiExplanation = true
        case .unavailable:
            break
        }
    }

    private func openAdvancedWiFi() {
        let decision = LinkaEntitlementPolicy.decision(for: .advancedWiFiDiagnostics, snapshot: entitlements.snapshot)
        guard decision.isGranted else {
            purchaseEntryPoint = .advancedWiFi; showPurchase = true; return
        }
        if advancedWiFiConfigured && advancedWiFiEnabled {
            showAdvancedActions = true
        } else if advancedWiFiConfigured {
            showAdvancedActions = true
        } else {
            advancedWiFiEnabled = true
            showAdvancedActions = true
        }
    }

    private func runAdvancedWiFiShortcut() {
        openURL(LinkaAdvancedWiFiIntegration.runShortcutURL)
    }

    private func importAdvancedWiFiShortcut() {
        #if canImport(UIKit)
        // O botão vive em um confirmationDialog. Espera o fechamento da
        // folha antes de pedir a troca para o app Atalhos.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            UIApplication.shared.open(LinkaAdvancedWiFiIntegration.importShortcutURL)
        }
        #else
        openURL(LinkaAdvancedWiFiIntegration.importShortcutURL)
        #endif
    }
}

typealias SettingsSheet = SettingsView

struct SubscriptionManagementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var entitlements: StoreKitEntitlementProvider
    @State private var isRestoring = false
    @State private var message: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    #if canImport(UIKit)
                    Button(LinkaCopy.value("settings.subscription.manage"), action: manageSubscription)
                    #else
                    Link(LinkaCopy.value("settings.subscription.manage"), destination: LinkaExternalLinks.subscriptionManagement)
                    #endif
                    Button(isRestoring ? LinkaCopy.value("settings.subscription.restoring") : LinkaCopy.value("settings.subscription.restore"), action: restore)
                        .disabled(isRestoring)
                } footer: {
                    Text(LinkaCopy.value("settings.subscription.footer"))
                }
                if let message { Section { Text(message).foregroundColor(.textSecondary) } }
            }
            .linkaSheetToolbar(title: LinkaCopy.value("linka.plus")) { dismiss() }
        }
    }

    #if canImport(UIKit)
    private func manageSubscription() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        Task { try? await AppStore.showManageSubscriptions(in: scene) }
    }
    #endif

    private func restore() {
        isRestoring = true; message = nil
        Task {
            do {
                let restored = try await entitlements.restore()
                isRestoring = false
                message = restored ? LinkaCopy.value("settings.subscription.restored") : LinkaCopy.value("settings.subscription.noPurchase")
            } catch {
                isRestoring = false; message = LinkaCopy.value("settings.subscription.restoreError")
            }
        }
    }
}
