import SwiftUI
import AppIntents
import LinkaEntitlements
import LinkaEngine
import MeasurementHistory
import NetworkCore
import LinkaModules
import LinkaAppIntents
import LinkaWidgetShared
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
struct LinkaApp: App {
    @StateObject private var entitlements: StoreKitEntitlementProvider
    @AppStorage("appAppearance") private var appAppearance = "system"
    @AppStorage(LinkaLanguagePreference.storageKey) private var languagePreference = LinkaLanguagePreference.system.rawValue

    init() {
        let entitlementProvider = StoreKitEntitlementProvider()
        _entitlements = StateObject(wrappedValue: entitlementProvider)

        let executor = LinkaAppIntentExecutor { action in
            let snapshot = await MainActor.run { entitlementProvider.snapshot }
            
            switch action {
            case .startSpeedTest:
                await MainActor.run {
                    AppIntentCoordinator.shared.requestStartSpeedTest()
                }
                return LinkaSystemActionResponse(action: .startSpeedTest)
                
            case .getLatestResult:
                let repository = LinkaMeasurementHistory.makeRepository(entitlements: entitlementProvider)
                let query = MeasurementQuery(limit: 1, sortOrder: .newestFirst)
                if let latest = try? await repository.measurements(matching: query).first {
                    var parts: [String] = []
                    let locale = LinkaLanguagePreference.currentLocale
                    if let down = latest.downloadMbps {
                        parts.append(LinkaCopy.format(
                            "appIntent.latestResult.download",
                            down.formatted(.number.precision(.fractionLength(0)).locale(locale))
                        ))
                    }
                    if let up = latest.uploadMbps {
                        parts.append(LinkaCopy.format(
                            "appIntent.latestResult.upload",
                            up.formatted(.number.precision(.fractionLength(0)).locale(locale))
                        ))
                    }
                    if let ping = latest.latencyMs {
                        parts.append(LinkaCopy.format(
                            "appIntent.latestResult.ping",
                            ping.formatted(.number.precision(.fractionLength(0)).locale(locale))
                        ))
                    }
                    
                    let resultString = parts.joined(separator: ", ")
                    return LinkaSystemActionResponse(action: .getLatestResult, value: resultString)
                }
                return LinkaSystemActionResponse(
                    action: .getLatestResult,
                    value: LinkaCopy.value("appIntent.latestResult.empty")
                )

            case .openHistory:
                // Histórico básico é Free; só insights e automações premium
                // continuam protegidos pela capability de integração Apple.
                await MainActor.run {
                    AppIntentCoordinator.shared.requestOpenHistory()
                }
                return LinkaSystemActionResponse(action: .openHistory)
                
            default:
                let decision = LinkaEntitlementPolicy.decision(
                    for: .appleIntegrations,
                    snapshot: snapshot
                )
                
                guard decision.isGranted else {
                    await MainActor.run {
                        AppIntentCoordinator.shared.requestPurchasePrompt()
                    }
                    return LinkaSystemActionResponse(action: action)
                }
                
                if action == .openLatestMeasurement {
                    await MainActor.run {
                        AppIntentCoordinator.shared.requestOpenLatestMeasurement()
                    }
                    return LinkaSystemActionResponse(action: .openLatestMeasurement)
                } else {
                    throw LinkaAppIntentExecutionError.notConfigured
                }
            }
        }
        AppDependencyManager.shared.add(dependency: executor)
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(entitlements)
                .preferredColorScheme(preferredColorScheme)
                .environment(\.locale, effectiveLocale)
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "linka",
                      url.host == "wifi-advanced",
                      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      let payload = components.queryItems?.first(where: { $0.name == "payload" })?.value else { return }
                if (try? AdvancedWiFiDiagnosticsInbox.importPayload(payload, entitlement: entitlements.snapshot)) != nil {
                    AppIntentCoordinator.shared.requestAdvancedWiFiDiagnosticsImport()
                }
            }
            .task {
                await entitlements.refreshSnapshot()
                syncWidgetLanguagePreference()
            }
            .onChange(of: languagePreference) { _ in syncWidgetLanguagePreference() }
        }
    }

    private var preferredColorScheme: ColorScheme? {
        LinkaAppearancePreference(rawValue: appAppearance)?.colorScheme
    }

    private var effectiveLocale: Locale {
        LinkaLanguagePreference.fromStoredValue(languagePreference).locale
    }

    private func syncWidgetLanguagePreference() {
        LinkaWidgetShared.writeLanguagePreference(
            LinkaLanguagePreference.fromStoredValue(languagePreference).rawValue
        )
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: LinkaWidgetShared.widgetKind)
        #endif
    }
}
