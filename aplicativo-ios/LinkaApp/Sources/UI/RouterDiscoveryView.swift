import SwiftUI
import WebKit

#if os(iOS)
struct WebView: UIViewRepresentable {
    let url: URL
    
    func makeUIView(context: Context) -> WKWebView {
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences = prefs
        return WKWebView(frame: .zero, configuration: config)
    }
    
    func updateUIView(_ uiView: WKWebView, context: Context) {
        let request = URLRequest(url: url)
        uiView.load(request)
    }
}

struct RouterWebView: View {
    let ipAddress: String
    @State private var url: URL?
    
    var body: some View {
        Group {
            if let url = url {
                WebView(url: url)
                    .navigationTitle(copy("router.title", "Router access"))
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                ProgressView(copy("common.loading", "Loading…"))
            }
        }
        .onAppear {
            if let parsedURL = URL(string: "http://\(ipAddress)") {
                url = parsedURL
            }
        }
    }

    private func copy(_ key: String, _ fallback: String) -> String {
        let locale = LinkaLanguagePreference.currentLocale
        let bundle = Bundle(path: Bundle.main.path(forResource: locale.identifier, ofType: "lproj") ?? "") ?? .main
        return bundle.localizedString(forKey: key, value: fallback, table: nil)
    }
}

struct RouterDiscoveryView: View {
    @StateObject private var scanner = GatewayScanner()
    @State private var savedPassword = ""
    private let service = "com.linka.router"
    
    var body: some View {
        List {
            Section(header: Text(copy("router.gateways", "Gateways found"))) {
                if scanner.isScanning {
                    HStack {
                        ProgressView()
                            .padding(.trailing, 8)
                        Text(copy("router.searching", "Searching for routers…"))
                    }
                } else if scanner.gateways.isEmpty {
                    Text(copy("router.empty", "No router was found on the local network."))
                        .foregroundColor(.secondary)
                } else {
                    ForEach(scanner.gateways) { gateway in
                        NavigationLink(destination: RouterWebView(ipAddress: gateway.ipAddress)) {
                            VStack(alignment: .leading) {
                                Text(gateway.manufacturer ?? gateway.hostname ?? copy("router.defaultName", "Router"))
                                    .font(.headline)
                                Text(gateway.ipAddress)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            
            Section(header: Text(copy("router.quickAccess", "Quick access"))) {
                Button(action: {
                    scanner.startScan()
                }) {
                    Text(scanner.isScanning ? copy("router.searching", "Searching for routers…") : copy("common.searchAgain", "Search again"))
                }
                .disabled(scanner.isScanning)
            }
            
            Section(header: Text(copy("router.password.title", "Router password manager (optional)")), footer: Text(copy("router.password.footer", "Your password is securely stored in this device's Keychain."))) {
                SecureField(copy("router.password.field", "Router password"), text: $savedPassword)
                Button(copy("common.savePassword", "Save password")) {
                    if let data = savedPassword.data(using: .utf8) {
                        KeychainHelper.shared.save(data, service: service, account: "router_admin")
                    }
                }
            }
        }
        .navigationTitle(copy("router.title", "Router access"))
        .onAppear {
            scanner.startScan()
            if let data = KeychainHelper.shared.read(service: service, account: "router_admin"),
               let pwd = String(data: data, encoding: .utf8) {
                savedPassword = pwd
            }
        }
    }

    private func copy(_ key: String, _ fallback: String) -> String {
        let locale = LinkaLanguagePreference.currentLocale
        let bundle = Bundle(path: Bundle.main.path(forResource: locale.identifier, ofType: "lproj") ?? "") ?? .main
        return bundle.localizedString(forKey: key, value: fallback, table: nil)
    }
}
#endif
