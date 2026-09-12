import SwiftUI
import LinkaEngine
import MeasurementHistory
import NetworkCore
import NetworkInsights
import LinkaEntitlements
import LinkaModules
import NetworkConnectivityTriage

enum AppRoute: Hashable {
    case settings
    case history
    case measurementDetail(NetworkMeasurement)
}

private enum AssistEntryPoint {
    case fresh
    case result(NetworkMeasurement)

    var measurement: NetworkMeasurement? {
        guard case .result(let measurement) = self else { return nil }
        return measurement
    }
}

struct MainView: View {
    private var mainTitle: String {
        switch viewModel.uiPhase {
        case .idle, .connectionChanged, .error:
            return LinkaCopy.value("home.title")
        case .connecting, .downloading, .uploading:
            return LinkaCopy.value("home.testing")
        case .done:
            return LinkaCopy.value("home.speed")
        }
    }

    @StateObject private var viewModel = SpeedTestViewModel()
    @StateObject private var healthCheck = LinkaHealthCheck()
    @EnvironmentObject private var entitlements: StoreKitEntitlementProvider
    @ObservedObject private var intentCoordinator = AppIntentCoordinator.shared

    @State private var navPath = NavigationPath()
    @State private var showMoreMetrics: Bool = false
    @State private var showPurchase: Bool = false
    @State private var purchaseEntryPoint: PurchaseEntryPoint = .settings
    @State private var showAssistProblemSelection: Bool = false
    @State private var showAssistResult: Bool = false
    @State private var assistEntryPoint: AssistEntryPoint = .fresh
    @State private var pendingAssistMeasurement = false
    @State private var pendingAdvancedWiFiMeasurement = false
    @State private var showAdvancedWiFiRecovery = false
    @State private var pendingAssistObjective: String?
    @State private var pendingAssistSubcategory: String?
    @State private var pendingAssistReportedProblem: String?
    @State private var showShareSheet: Bool = false
    @State private var showDetails: Bool = false
    @State private var showUsage: Bool = false
    @State private var showConnectionPath: Bool = false
    @State private var showConnectivityTriage: Bool = false
    @State private var showExpertModeMigrationBanner: Bool = false
    @State private var ringScale: CGFloat = 1.0
    @Namespace private var animation

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(LinkaWiFiPreferences.advancedConfiguredKey) private var advancedWiFiConfigured = false
    @AppStorage(LinkaWiFiPreferences.advancedDiagnosticsEnabledKey) private var advancedWiFiEnabled = true

    private var currentMeasurement: NetworkMeasurement? {
        guard viewModel.uiPhase == .done else { return nil }
        // A medição exibida, compartilhada e enviada ao Assist precisa ser a
        // mesma instância que o ViewModel acabou de persistir. Reconstruí-la
        // aqui gerava um UUID novo em cada redraw e fazia o Assist analisar a
        // mesma coleta mais de uma vez.
        return viewModel.latestFinishedMeasurement
    }

    /// O CTA do resultado trabalha estritamente com a amostra daquele
    /// resultado. Já o Assist iniciado pela Home (ou outra entrada fresca)
    /// não pode receber a última medição enquanto sua própria coleta ainda
    /// acontece — mesmo que a tela principal ainda esteja mostrando um
    /// resultado anterior por baixo do sheet.
    private var assistMeasurement: NetworkMeasurement? {
        switch assistEntryPoint {
        case .result(let measurement):
            return measurement
        case .fresh:
            return pendingAssistMeasurement ? nil : currentMeasurement
        }
    }

    private var latestMeasurementForIntent: NetworkMeasurement? {
        viewModel.latestFinishedMeasurement ?? viewModel.recentMeasurements.first
    }

    private var isPlusActive: Bool {
        LinkaEntitlementPolicy.decision(
            for: .assist,
            snapshot: entitlements.snapshot,
            at: Date()
        ).isGranted
    }

    private var canUseUsageDiagnostics: Bool {
        LinkaEntitlementPolicy.decision(
            for: .usageDiagnostics,
            snapshot: entitlements.snapshot
        ).isGranted
    }

    private var connectionPathReport: ConnectionPathReport? {
        if viewModel.uiPhase == .done, let currentMeasurement {
            return ConnectionPathEvaluator().evaluate(currentMeasurement)
        }
        return nil
    }

    private var usageSuitabilityReport: UsageSuitabilityReport? {
        guard let currentMeasurement else { return nil }
        return UsageSuitabilityEvaluator().evaluate(currentMeasurement)
    }

    private var usageQualityLevel: UsageQualityLevel? {
        guard let usageSuitabilityReport else { return nil }
        return UsageSuitabilityCopy.qualityLevel(for: usageSuitabilityReport)
    }

    private var videoCallVerdict: (label: String, color: Color) {
        let dl = viewModel.downloadSpeed
        let ul = viewModel.uploadSpeed
        let ping = Double(viewModel.ping)
        let loss = viewModel.packetLossPercent ?? 0

        if dl >= 15 && ul >= 5 && ping <= 60 && loss < 2 {
            return (LinkaCopy.value("home.verdict.good"), .statusGood)
        } else if dl >= 5 && ul >= 1.5 && ping <= 120 && loss < 5 {
            return (LinkaCopy.value("home.verdict.fair"), .statusAttention)
        } else {
            return (LinkaCopy.value("home.verdict.poor"), .statusCritical)
        }
    }

    private var gamingVerdict: (label: String, color: Color) {
        let ping = Double(viewModel.ping)
        let jitter = viewModel.jitter
        let loss = viewModel.packetLossPercent ?? 0

        if ping <= 40 && jitter <= 20 && loss < 1 {
            return (LinkaCopy.value("home.verdict.good"), .statusGood)
        } else if ping <= 90 && loss < 3 {
            return (LinkaCopy.value("home.verdict.fair"), .statusAttention)
        } else {
            return (LinkaCopy.value("home.verdict.poor"), .statusCritical)
        }
    }

    private var streamingVerdict: (label: String, color: Color) {
        let dl = viewModel.downloadSpeed
        let loss = viewModel.packetLossPercent ?? 0

        if dl >= 25 && loss < 2 {
            return (LinkaCopy.value("home.verdict.4k"), .statusGood)
        } else if dl >= 10 {
            return (LinkaCopy.value("home.verdict.hd"), .statusGood)
        } else {
            return (LinkaCopy.value("home.verdict.sd"), .statusAttention)
        }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()

                activeMeasurementView
            }
            .navigationTitle(mainTitle)
            .navigationDestination(for: AppRoute.self) { route in
                destinationView(for: route)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if viewModel.uiPhase == .done {
                        Button {
                            withAnimation {
                                viewModel.resetToIdle()
                            }
                        } label: {
                            Image(systemName: "house")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.textPrimary)
                        }
                        .accessibilityLabel(LinkaCopy.value("home.accessibility.back"))
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if viewModel.uiPhase == .idle || viewModel.uiPhase == .error || viewModel.uiPhase == .connectionChanged {
                        Button { navPath.append(AppRoute.history) } label: {
                            Image(systemName: "clock")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.textPrimary)
                        }
                        .accessibilityLabel(LinkaCopy.value("home.accessibility.history"))
                    }
                    if viewModel.uiPhase == .done {
                        Button {
                            showShareSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.textPrimary)
                        }
                        .accessibilityLabel(LinkaCopy.value("home.accessibility.share"))
                    }
                    if viewModel.uiPhase == .idle || viewModel.uiPhase == .done || viewModel.uiPhase == .error || viewModel.uiPhase == .connectionChanged {
                        Button { navPath.append(AppRoute.settings) } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.textPrimary)
                        }
                        .accessibilityLabel(LinkaCopy.value("home.accessibility.settings"))
                    }
                }
            }
            .sheet(
                isPresented: $showAssistProblemSelection,
                onDismiss: beginPendingAssistCollection
            ) {
                AssistProblemSelectionView(
                    currentMeasurement: assistEntryPoint.measurement,
                    recentMeasurements: [],
                    onStartFreshMeasurement: { objective, subcategory, reportedProblem in
                        startAssistMeasurement(objective: objective, subcategory: subcategory, reportedProblem: reportedProblem)
                    },
                    entitlements: entitlements
                )
            }
            .sheet(isPresented: $showAssistResult) {
                AssistView(
                    currentMeasurement: assistMeasurement,
                    recentMeasurements: [],
                    isCollectingMeasurement: pendingAssistMeasurement,
                    objective: pendingAssistObjective,
                    subcategory: pendingAssistSubcategory,
                    reportedProblem: pendingAssistReportedProblem,
                    onRetry: { retryAssistMeasurement() },
                    onShowDetails: { showDetails = true },
                    entitlements: entitlements
                )
            }
        .onChange(of: intentCoordinator.pendingStartSpeedTest) { pending in
            guard pending else { return }
            viewModel.startTest()
            intentCoordinator.consumeStartSpeedTestRequest()
        }
        .onChange(of: viewModel.uiPhase) { phase in
            handleAssistMeasurementCompletion(phase)
        }
        .onChange(of: intentCoordinator.pendingAdvancedWiFiDiagnosticsImport) { pending in
            guard pending else { return }
            viewModel.consumePendingAdvancedWiFiDiagnostics()
            intentCoordinator.consumeAdvancedWiFiDiagnosticsImport()
            guard pendingAdvancedWiFiMeasurement else { return }
            pendingAdvancedWiFiMeasurement = false
            beginSpeedTest()
        }
        .onChange(of: intentCoordinator.pendingPurchasePrompt) { pending in
            guard pending else { return }
            purchaseEntryPoint = .settings
            showPurchase = true
            intentCoordinator.consumePurchasePrompt()
        }
        .onChange(of: intentCoordinator.pendingOpenHistory) { pending in
            handleOpenHistoryRequest(pending)
        }
        .onChange(of: intentCoordinator.pendingOpenLatestMeasurement) { pending in
            handleOpenLatestMeasurementRequest(pending)
        }
        .sheet(isPresented: $showPurchase) {
            PurchaseSheet(entryPoint: purchaseEntryPoint) {
                if purchaseEntryPoint == .assist { showAssistProblemSelection = true }
            }
            .environmentObject(entitlements)
        }
        .sheet(isPresented: $showConnectivityTriage) {
            ConnectivityTriageView(onRetry: { viewModel.startTest() })
        }
        .confirmationDialog(LinkaCopy.value("home.advancedWiFiRecovery.title"), isPresented: $showAdvancedWiFiRecovery, titleVisibility: .visible) {
            Button(LinkaCopy.value("common.tryAgain")) { startSpeedTest() }
            Button(LinkaCopy.value("home.advancedWiFiRecovery.measureWithout")) { beginSpeedTest() }
            Button(LinkaCopy.value("common.cancel"), role: .cancel) {}
        } message: {
            Text(LinkaCopy.value("home.advancedWiFiRecovery.message"))
        }
        .shareMeasurementSheet(isPresented: $showShareSheet, measurement: currentMeasurement)
        .onChange(of: showShareSheet) { isPresented in
            if !isPresented { requestAppStoreReviewAfterResultInteraction() }
        }
        .sheet(isPresented: $showDetails) {
            NavigationStack {
                MeasurementDetailView(measurement: currentMeasurement, duration: viewModel.testDuration)
                    .environmentObject(entitlements)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(LinkaCopy.value("common.back")) {
                                showDetails = false
                            }
                        }
                    }
            }
        }
        .onChange(of: showDetails) { isPresented in
            if !isPresented { requestAppStoreReviewAfterResultInteraction() }
        }
        .sheet(isPresented: $showUsage) {
            UsageDiagnosticsView(measurement: currentMeasurement)
        }
        .sheet(isPresented: $showConnectionPath) {
            if let connectionPathReport { ConnectionPathDetailView(report: connectionPathReport) }
        }
        .sheet(isPresented: $showExpertModeMigrationBanner, onDismiss: {
            ExpertModeMigrationBannerState.markSeen()
        }) {
            ExpertModeMigrationBanner(
                onOpenPurchase: {
                    showExpertModeMigrationBanner = false
                    purchaseEntryPoint = .settings
                    showPurchase = true
                },
                onDismiss: { showExpertModeMigrationBanner = false }
            )
            .presentationDetents([.medium])
        }
        .onAppear {
            viewModel.refreshLiveNetwork()
            healthCheck.start()
        }
        .onDisappear {
            healthCheck.stop()
        }
        .animation(reduceMotion ? nil : LinkaMotion.spring, value: viewModel.uiPhase)
        .onChange(of: scenePhase) { newPhase in
            viewModel.handleScenePhaseChange(newPhase)
            switch newPhase {
            case .active:
                healthCheck.start()
                recoverAdvancedWiFiMeasurementIfNeeded()
            case .background:
                healthCheck.stop()
            case .inactive:
                break
            }
        }
        .onChange(of: viewModel.uiPhase) { handleUIPhaseChange($0) }
        }
    }

    // MARK: - Subviews

    private var activeMeasurementView: AnyView {
        switch viewModel.uiPhase {
        case .error:
            return AnyView(errorView)
        case .connectionChanged:
            return AnyView(connectionChangedView)
        case .idle:
            return AnyView(idleView)
        case .connecting, .downloading, .uploading:
            return AnyView(measuringView)
        case .done:
            return AnyView(resultView)
        }
    }

    private func destinationView(for route: AppRoute) -> AnyView {
        switch route {
        case .settings:
            return AnyView(SettingsView().environmentObject(entitlements))
        case .history:
            return AnyView(
                HistoryView(onSelectMeasurement: selectHistoricalMeasurement)
                    .environmentObject(entitlements)
            )
        case .measurementDetail(let measurement):
            return AnyView(
                HistoricalMeasurementDetailView(
                    measurement: measurement,
                    onStartNewMeasurementWithAdvancedWiFi: startNewMeasurementFromHistory
                )
                .environmentObject(entitlements)
            )
        }
    }

    private func handleUIPhaseChange(_ newPhase: SpeedTestUIPhase) {
        if case .error = newPhase {
        } else {
            showConnectivityTriage = false
        }
        switch newPhase {
        case .uploading:
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            #endif
            guard !reduceMotion else { return }
            withAnimation(LinkaMotion.pulse) { ringScale = 1.05 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                withAnimation(LinkaMotion.pulse) { ringScale = 1.0 }
            }
        case .downloading, .done:
            #if canImport(UIKit)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        default:
            break
        }
        guard newPhase == .done else { return }
        if !isPlusActive, !ExpertModeMigrationBannerState.hasBeenSeen() {
            showExpertModeMigrationBanner = true
        }
        if let category = connectionPathReport?.category, category != .healthy {
            #if canImport(UIKit)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            #endif
        }
    }

    private var isReviewPromptSafeToPresent: Bool {
        AppStoreReviewPromptPresentationPolicy.isSafe(
            sceneIsActive: scenePhase == .active,
            resultIsVisible: navPath.isEmpty && viewModel.uiPhase == .done,
            hasBlockingPresentation: showAssistProblemSelection
                || showAssistResult
                || showPurchase
                || showShareSheet
                || showDetails
                || showUsage
                || showConnectionPath
                || showConnectivityTriage
                || showExpertModeMigrationBanner
                || showAdvancedWiFiRecovery
        )
    }

    /// Só pede depois de uma ação no resultado; nunca na abertura ou no fim
    /// da medição. A espera preserva o número e o CTA de reteste como foco.
    private func requestAppStoreReviewAfterResultInteraction() {
        guard isReviewPromptSafeToPresent else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard isReviewPromptSafeToPresent,
                  let history = await viewModel.appStoreReviewHistory() else {
                return
            }

            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            let policy = AppStoreReviewPolicy()
            guard policy.shouldRequestReview(
                completedMeasurementCount: history.completedCount,
                firstCompletedMeasurementAt: history.firstCompletedAt,
                hasInteractedWithCurrentResult: true,
                appVersion: version
            ) else { return }
            policy.recordAutomaticRequest(appVersion: version)
            requestReview()
        }
    }

    // MARK: - Subviews

    // 1. Início (Idle)
    private var idleView: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    // Título será fornecido via navigationTitle no NavigationStack
                    VStack(spacing: 8) {
                        LiveConnectionPathView(
                            kind: viewModel.liveConnectionKind,
                            label: viewModel.liveNetworkLabel
                        )
                    }
                    .padding(.top, 24)
                    .padding(.horizontal, 24)

                    Spacer(minLength: 34)

                    VStack(spacing: 8) {
                        Image(systemName: heroStateIcon)
                            .font(.system(size: 40))
                            .foregroundColor(heroStateIconColor)

                        Text(heroStateTitle)
                            .font(.displayMedium)
                            .foregroundColor(.textPrimary)

                        Text(heroStateSubtitle)
                            .font(.bodyRegular)
                            .foregroundColor(.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 24)

                    Spacer(minLength: 38)

                    VStack(spacing: 12) {
                        // Botão Primário Analisar Rede
                        Button(action: {
                            startSpeedTest()
                        }) {
                            Text(LinkaCopy.value("home.testSpeed"))
                                .multilineTextAlignment(.center)
                        }
                        .buttonStyle(.linkaPrimary)

                        // Card do Último Teste
                        if let latest = viewModel.latestFinishedMeasurement {
                            Button {
                                navPath.append(AppRoute.history)
                            } label: {
                                HStack(alignment: .center, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(LinkaCopy.value("home.lastTest"))
                                            .font(.bodySmallStrong)
                                            .foregroundColor(.textPrimary)
                                        Text(LinkaCopy.format("home.lastTest.value", formatted(latest.downloadMbps ?? 0), formatRelativeTime(latest.measuredAt)))
                                            .font(.monoCaption)
                                            .foregroundColor(.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.captionSmall)
                                        .foregroundColor(.textSecondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 52)
                                .linkaCard()
                            }
                            .buttonStyle(.plain)
                        }

                        // Card Assist
                        Button {
                            requestAssist(from: .fresh)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Assist ✦")
                                    .font(.monoCaption)
                                    .textCase(.uppercase)
                                    .foregroundColor(.brandAccentWarm)
                                Text(LinkaCopy.value("home.assist.cta"))
                                    .font(.captionSmall)
                                    .foregroundColor(.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .linkaCard()
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                }
                .frame(minHeight: proxy.size.height)
            }
        }
    }

    // 2. Medindo (Connecting / Downloading / Uploading)
    private var measuringView: some View {
        VStack(spacing: 0) {
            Spacer()

            MetricRing(
                connecting: viewModel.uiPhase == .connecting,
                progress: viewModel.progress,
                value: ringValue,
                unit: viewModel.uiPhase == .connecting ? nil : "Mbps",
                size: 160,
                animation: animation,
                matchedId: "downloadValue"
            )
            .scaleEffect(ringScale)
            .padding(.bottom, 28)

            Text(phaseLabel)
                .font(.bodyRegular)
                .foregroundColor(.textSecondary)
                .padding(.bottom, 14)

            PhaseDots(
                phases: [
                    (key: "downloading", label: LinkaCopy.value("metric.download")),
                    (key: "uploading", label: LinkaCopy.value("metric.upload"))
                ],
                activeKey: activePhaseKey
            )

            Button(action: {
                viewModel.skipOrCancel()
            }) {
                Text(LinkaCopy.value("common.cancel"))
                    .font(.bodySmall)
                    .foregroundColor(.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 20)

            Spacer()
        }
    }

    // 3. Resultado (Done)
    private var resultView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                

                // 1. Download Hero em número inteiro ocupando toda a largura
                VStack(spacing: 2) {
                    Text("\(Int(round(viewModel.downloadSpeed)))")
                        .font(.heroValueHuge)
                        .foregroundColor(.textPrimary)
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)

                    Text(LinkaCopy.value("home.downloadUnit"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.textSecondary)
                }
                .padding(.top, 16)
                .padding(.bottom, 16)

                // 2. Botão "Mais" com seta para baixo
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        showMoreMetrics.toggle()
                    }
                    if showMoreMetrics { requestAppStoreReviewAfterResultInteraction() }
                } label: {
                    HStack(spacing: 5) {
                        Text(LinkaCopy.value("common.more"))
                            .font(.bodySmallStrong)
                        Image(systemName: showMoreMetrics ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, showMoreMetrics ? 14 : 22)

                // Demais métricas reveladas: Upload, Ping e Perdas lado a lado
                if showMoreMetrics {
                    HStack(spacing: 0) {
                        metricColumn(title: LinkaCopy.value("metric.upload"), value: metricValue(viewModel.uploadSpeed, isMeasured: viewModel.hasMeasuredUpload), unit: viewModel.hasMeasuredUpload ? "Mbps" : nil)
                        Divider().frame(height: 32)
                        metricColumn(title: LinkaCopy.value("metric.ping"), value: metricValue(Double(viewModel.ping), isMeasured: viewModel.hasMeasuredPing), unit: viewModel.hasMeasuredPing ? "ms" : nil)
                        Divider().frame(height: 32)
                        metricColumn(title: LinkaCopy.value("metric.loss"), value: viewModel.packetLossPercent.map { "\(Int(round($0)))" } ?? LinkaCopy.value("metric.notMeasured"), unit: viewModel.packetLossPercent == nil ? nil : "%")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 22)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // 3. Casos de Uso (Vídeo, Jogos, Streaming) estilo caminho de rede
                ResultUsageCasesView(
                    videoCall: videoCallVerdict,
                    gaming: gamingVerdict,
                    streaming: streamingVerdict
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 18)

                // 4. CTA para o Assist: "Problemas com sua conexão?"
                Button {
                    requestAssistFromResult()
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(LinkaCopy.value("home.assist.cta"))
                                .font(.bodyRegularStrong)
                                .foregroundColor(.textPrimary)
                            Text(LinkaCopy.value("home.assist.resultMessage"))
                                .font(.captionSmall)
                                .foregroundColor(.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.brandAccentWarm)
                            .frame(width: 36, height: 36)
                            .background(Color.brandAccentWarm.opacity(0.12), in: Circle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)

                // 5. Botão Testar Novamente
                Button(action: {
                    startSpeedTest()
                }) {
                    Text(LinkaCopy.value("common.testAgain"))
                }
                .buttonStyle(.linkaPrimary)
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
        }
    }

    private func metricColumn(title: String, value: String, unit: String?) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.captionSmall)
                .foregroundColor(.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.headline.weight(.bold))
                    .foregroundColor(.textPrimary)
                if let unit {
                    Text(unit)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func metricValue(_ value: Double, isMeasured: Bool) -> String {
        isMeasured ? "\(Int(round(value)))" : LinkaCopy.value("metric.notMeasured")
    }

    // 4. Erro (Error)
    private var errorView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 36, weight: .medium))
                .foregroundColor(.textSecondary)

            VStack(spacing: 8) {
                Text(errorTitle)
                    .font(.displayMedium)
                    .foregroundColor(.textPrimary)

                Text(errorMessage)
                    .font(.bodyRegular)
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)

            Button(action: {
                startSpeedTest()
            }) {
                Text(LinkaCopy.value("common.tryAgain"))
            }
            .buttonStyle(.linkaPrimary)
            .padding(.horizontal, 24)
            .padding(.top, 4)

            Button(LinkaCopy.value("home.checkConnection")) {
                showConnectivityTriage = true
            }
            .buttonStyle(.linkaSecondary)
            .accessibilityHint(LinkaCopy.value("home.checkConnection.hint"))

            Spacer()
        }
    }

    private var connectionChangedView: some View {
        VStack(spacing: 20) {
            Spacer()
            LiveConnectionPathView(kind: viewModel.liveConnectionKind, label: viewModel.liveNetworkLabel)
                .padding(.horizontal, 24)
            VStack(spacing: 8) {
                Text(LinkaCopy.value("home.connectionChanged.title"))
                    .font(.displayMedium)
                    .foregroundColor(.textPrimary)
                Text(LinkaCopy.value("home.connectionChanged.message"))
                    .font(.bodyRegular)
                    .foregroundColor(.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            Button { startSpeedTest() } label: {
                Text(LinkaCopy.value("home.connectionChanged.cta"))
            }
            .buttonStyle(.linkaPrimary)
            .padding(.horizontal, 24)
            Spacer()
        }
    }

    // MARK: - Idle hero state

    /// Qualidade da conexão em repouso baseada no ping medido pelo HealthCheck
    private enum IdleConnectionQuality {
        case unknown       // sem dados ainda
        case offline       // sem internet
        case good          // ping <= 80ms
        case fair          // ping 81–200ms
        case poor          // ping > 200ms
    }

    private var idleConnectionQuality: IdleConnectionQuality {
        guard viewModel.liveConnectionKind != nil else { return .offline }
        guard healthCheck.isOnline else { return .offline }
        guard let ping = healthCheck.pingMs else { return .unknown }
        if ping <= 80 { return .good }
        if ping <= 200 { return .fair }
        return .poor
    }

    private var heroStateIcon: String {
        switch idleConnectionQuality {
        case .unknown:  return "checkmark.circle.fill"
        case .offline:  return "wifi.exclamationmark"
        case .good:     return "checkmark.circle.fill"
        case .fair:     return "exclamationmark.circle.fill"
        case .poor:     return "exclamationmark.triangle.fill"
        }
    }

    private var heroStateIconColor: Color {
        switch idleConnectionQuality {
        case .unknown:  return .statusGood
        case .offline:  return .statusCritical
        case .good:     return .statusGood
        case .fair:     return .statusAttention
        case .poor:     return .statusCritical
        }
    }

    private var heroStateTitle: String {
        switch idleConnectionQuality {
        case .unknown:  return viewModel.liveConnectionKind == nil ? LinkaCopy.value("home.offline") : LinkaCopy.value("home.checking")
        case .offline:  return LinkaCopy.value("home.offline")
        case .good:     return LinkaCopy.value("home.hero.good.title")
        case .fair:     return LinkaCopy.value("home.hero.fair.title")
        case .poor:     return LinkaCopy.value("home.hero.poor.title")
        }
    }

    private var heroStateSubtitle: String {
        switch idleConnectionQuality {
        case .unknown:  return viewModel.liveConnectionKind == nil
            ? LinkaCopy.value("home.hero.connectToAnalyze")
            : LinkaCopy.value("home.hero.measuringQuality")
        case .offline:  return LinkaCopy.value("home.hero.connectToAnalyze")
        case .good:     return LinkaCopy.value("home.hero.good.subtitle")
        case .fair:     return LinkaCopy.value("home.hero.fair.subtitle")
        case .poor:     return LinkaCopy.value("home.hero.poor.subtitle")
        }
    }

    /// Frase natural com os dados reais do HealthCheck, exibida abaixo do subtítulo
    private var heroStateDetail: String? {
        guard healthCheck.isOnline, healthCheck.pingMs != nil else { return nil }

        var parts: [String] = []

        if let ping = healthCheck.pingMs, ping > 0 {
            parts.append(LinkaCopy.format("home.health.ping", Int(ping)))
        }
        if let jitter = healthCheck.jitterMs, jitter > 0 {
            parts.append(LinkaCopy.format("home.health.jitter", Int(jitter)))
        }
        if let dns = healthCheck.dnsMs, dns > 0 {
            parts.append(LinkaCopy.format("home.health.dns", Int(dns)))
        }

        guard !parts.isEmpty else { return nil }

        // Monta frase natural
        var sentence = parts.joined(separator: ", ")
        sentence = sentence.prefix(1).uppercased() + sentence.dropFirst()
        return sentence + "."
    }


    private var simpleNetworkContext: String? {
        if viewModel.connectionKind == .wifi {
            if let ssid = viewModel.wifiContext?.ssid {
                if let band = viewModel.wifiBandGHz {
                    let fractionLength = band.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1
                    let bandStr = band.formatted(
                        .number
                            .precision(.fractionLength(fractionLength))
                            .locale(LinkaLanguagePreference.currentLocale)
                    )
                    return "\(ssid) · \(bandStr) GHz"
                }
                return ssid
            }
            return LinkaCopy.value("network.wifi")
        } else if viewModel.connectionKind == .cellular {
            if !viewModel.liveNetworkLabel.isEmpty {
                return viewModel.liveNetworkLabel
            }
            return LinkaCopy.value("network.cellular")
        } else if viewModel.connectionKind == .ethernet {
            return LinkaCopy.value("network.ethernet")
        }
        return nil
    }

    private var liveConnectionType: String {
        switch viewModel.liveConnectionKind {
        case .wifi: return LinkaCopy.value("network.wifi")
        case .cellular: return LinkaCopy.value("network.cellular")
        case .ethernet: return LinkaCopy.value("network.ethernet")
        case .other: return LinkaCopy.value("network.other")
        case nil: return LinkaCopy.value("home.offline")
        }
    }

    private var liveConnectionName: String {
        viewModel.liveNetworkLabel.isEmpty ? LinkaCopy.value("home.currentConnection") : viewModel.liveNetworkLabel
    }

    private var liveConnectionIcon: String {
        switch viewModel.liveConnectionKind {
        case .wifi: return "wifi"
        case .cellular: return "antenna.radiowaves.left.and.right"
        case .ethernet: return "cable.connector"
        case .other: return "network"
        case nil: return "wifi.exclamationmark"
        }
    }

    private var ringValue: String {
        switch viewModel.uiPhase {
        case .idle, .connecting:
            return LinkaCopy.value("home.preparing")
        case .downloading:
            return formatted(viewModel.downloadSpeed)
        case .uploading, .done:
            return formatted(viewModel.uploadSpeed)
        case .error, .connectionChanged:
            return ""
        }
    }

    private func formatted(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(LinkaLanguagePreference.currentLocale))
    }

    private var phaseLabel: String {
        switch viewModel.uiPhase {
        case .idle, .connecting:
            return LinkaCopy.value("home.phase.connecting")
        case .downloading:
            return LinkaCopy.value("home.phase.downloading")
        case .uploading, .done:
            return LinkaCopy.value("home.phase.uploading")
        case .error, .connectionChanged:
            return ""
        }
    }

    private var activePhaseKey: String {
        switch viewModel.uiPhase {
        case .idle, .connecting:
            return ""
        case .downloading:
            return "downloading"
        case .uploading, .done:
            return "uploading"
        case .error, .connectionChanged:
            return ""
        }
    }

    private var errorTitle: String {
        switch viewModel.failureReason {
        case .offline:
            return LinkaCopy.value("home.offline")
        case .connectionLost:
            return LinkaCopy.value("home.error.connectionLost.title")
        case nil:
            return LinkaCopy.value("home.error.generic.title")
        }
    }

    private var errorMessage: String {
        switch viewModel.failureReason {
        case .offline:
            return LinkaCopy.value("home.error.offline.message")
        case .connectionLost:
            return LinkaCopy.value("home.error.connectionLost.message")
        case nil:
            return LinkaCopy.value("home.error.generic.message")
        }
    }

    private func formatRelativeTime(_ date: Date) -> String {
        let locale = LinkaLanguagePreference.currentLocale
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return LinkaCopy.format("home.relative.today", time)
        } else if calendar.isDateInYesterday(date) {
            return LinkaCopy.format("home.relative.yesterday", time)
        } else {
            return date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
        }
    }

    private func startSpeedTest() {
        let advancedWiFiAllowed = LinkaEntitlementPolicy.decision(
            for: .advancedWiFiDiagnostics,
            snapshot: entitlements.snapshot,
            at: Date()
        ).isGranted
        if viewModel.liveConnectionKind == .wifi,
           advancedWiFiConfigured,
           advancedWiFiEnabled,
           advancedWiFiAllowed {
            pendingAdvancedWiFiMeasurement = true
            if triggerWiFiAdvancedShortcut() {
                return
            }
            pendingAdvancedWiFiMeasurement = false
        }
        beginSpeedTest()
    }

    private func startAssistMeasurement(
        objective: String?,
        subcategory: String?,
        reportedProblem: String?
    ) {
        pendingAssistObjective = objective
        pendingAssistSubcategory = subcategory
        pendingAssistReportedProblem = reportedProblem
        pendingAssistMeasurement = true
        // A coleta só começa depois que o seletor fechar e o sheet do Assist
        // já estiver visível. Assim o Speed Test nunca toma a tela.
    }

    private func requestAssist(from entryPoint: AssistEntryPoint) {
        assistEntryPoint = entryPoint
        if isPlusActive {
            showAssistProblemSelection = true
        } else {
            purchaseEntryPoint = .assist
            showPurchase = true
        }
    }

    /// O CTA da tela de resultado nunca pode cair no caminho de coleta nova.
    /// A ausência de uma amostra é uma inconsistência de estado, não uma
    /// autorização para reiniciar o Speed Test.
    private func requestAssistFromResult() {
        guard let measurement = currentMeasurement else { return }
        requestAssist(from: .result(measurement))
    }

    private func selectHistoricalMeasurement(_ measurement: NetworkMeasurement) {
        navPath.append(AppRoute.measurementDetail(measurement))
    }

    private func startNewMeasurementFromHistory() {
        navPath = NavigationPath()
        startSpeedTest()
    }

    private func handleOpenHistoryRequest(_ pending: Bool) {
        guard pending else { return }
        navPath.append(AppRoute.history)
        intentCoordinator.consumeOpenHistory()
    }

    private func handleAssistMeasurementCompletion(_ phase: SpeedTestUIPhase) {
        guard phase == .done, pendingAssistMeasurement else { return }
        pendingAssistMeasurement = false
        showAssistResult = true
    }

    private func handleOpenLatestMeasurementRequest(_ pending: Bool) {
        guard pending else { return }
        if isPlusActive, let latest = latestMeasurementForIntent {
            navPath.append(AppRoute.measurementDetail(latest))
        } else if !isPlusActive {
            purchaseEntryPoint = .shortcut
            showPurchase = true
        }
        intentCoordinator.consumeOpenLatestMeasurement()
    }

    private func retryAssistMeasurement() {
        pendingAssistMeasurement = true
        startSpeedTest()
    }

    private func beginPendingAssistCollection() {
        guard pendingAssistMeasurement, !showAssistResult else { return }
        showAssistResult = true

        // Dá ao sheet do Assist a primeira apresentação antes de iniciar a
        // coleta. O teste segue ativo por trás dele, inclusive no retorno do
        // Atalho Wi-Fi avançado.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard pendingAssistMeasurement else { return }
            startSpeedTest()
        }
    }

    private func triggerWiFiAdvancedShortcut() -> Bool {
        #if canImport(UIKit)
        if UIApplication.shared.canOpenURL(LinkaAdvancedWiFiIntegration.runShortcutURL) {
            UIApplication.shared.open(LinkaAdvancedWiFiIntegration.runShortcutURL, options: [:], completionHandler: nil)
            return true
        }
        #endif
        return false
    }

    private func beginSpeedTest() {
        withAnimation {
            viewModel.startTest()
        }
    }

    private func recoverAdvancedWiFiMeasurementIfNeeded() {
        guard pendingAdvancedWiFiMeasurement else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard pendingAdvancedWiFiMeasurement,
                  !intentCoordinator.pendingAdvancedWiFiDiagnosticsImport else { return }
            pendingAdvancedWiFiMeasurement = false
            showAdvancedWiFiRecovery = true
        }
    }
}

private struct ResultUsageCasesView: View {
    let videoCall: (label: String, color: Color)
    let gaming: (label: String, color: Color)
    let streaming: (label: String, color: Color)

    var body: some View {
        HStack(spacing: 12) {
            usageNode(
                title: LinkaCopy.value("home.usage.videoCalls"),
                icon: "video",
                result: videoCall.label,
                color: videoCall.color
            )
            usageNode(
                title: LinkaCopy.value("home.usage.onlineGaming"),
                icon: "gamecontroller",
                result: gaming.label,
                color: gaming.color
            )
            usageNode(
                title: LinkaCopy.value("home.usage.streaming"),
                icon: "play.tv",
                result: streaming.label,
                color: streaming.color
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .linkaCard(cornerRadius: LinkaRadius.lg)
    }

    private func usageNode(title: String, icon: String, result: String, color: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(.textPrimary)
                .frame(width: 44, height: 44)
                .background(Color.surfacePage, in: Circle())

            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 28)

            LinkaStatusBadge(result, color: color)
        }
        .frame(maxWidth: .infinity)
    }
}
