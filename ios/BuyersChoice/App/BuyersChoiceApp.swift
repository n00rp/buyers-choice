import SwiftUI
import UserNotifications

@main
struct BuyersChoiceApp: App {
    @State private var store = DataStore()
    @State private var user = UserStore()
    @Environment(\.scenePhase) private var phase

    init() {
        // Måste vara satt innan appen har startat, annars tappas trycket på notisen som öppnade den.
        UNUserNotificationCenter.current().delegate = NotificationHandler.shared
        CarWatch.register()
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = UIColor(Theme.bg)
        nav.titleTextAttributes = [.font: UIFont(name: "Inter-SemiBold", size: 17) ?? .systemFont(ofSize: 17, weight: .semibold), .foregroundColor: UIColor(Theme.text)]
        nav.largeTitleTextAttributes = [.font: UIFont(name: "Fraunces-SemiBold", size: 34) ?? .systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor(Theme.text)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(Theme.accent)

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundColor = UIColor(Theme.bg).withAlphaComponent(0.92)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(user)
                .preferredColorScheme(.light)
                .tint(Theme.accent)
                .task { await store.load() }
                .onChange(of: phase) { _, p in
                    if p == .active { Task { await PlanWatch.check(); await PermitWatch.check(); await PoliceWatch.check(); await CleaningWatch.check(); await CarWatch.shared.check() } }
                    if p == .background { PlanWatch.schedule() }
                }
        }
        .backgroundTask(.appRefresh(PlanWatch.taskID)) {
            PlanWatch.schedule()
            await PlanWatch.check()
            await PermitWatch.check()
            await PoliceWatch.check()
            await CleaningWatch.check()
            await CarWatch.shared.check()
        }
    }
}

struct RootView: View {
    @Environment(DataStore.self) private var store
    @Environment(UserStore.self) private var user
    @State private var tab = Tab.search
    @State private var searchPath = NavigationPath()
    @State private var savedPath = NavigationPath()
    @State private var incoming: BrfJob?

    enum Tab { case search, saved, about }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $searchPath) {
                SearchView { searchPath.append(AddressRoute(id: $0.id)) }
                    .navigationDestination(for: AddressRoute.self) { ReportView(addressID: $0.id) }
                    .navigationDestination(for: CompareRoute.self) { CompareView(ids: $0.ids) }
            }
            .tabItem { Label("Sök", systemImage: "magnifyingglass") }
            .tag(Tab.search)

            NavigationStack(path: $savedPath) {
                SavedView()
                    .navigationDestination(for: AddressRoute.self) { ReportView(addressID: $0.id) }
                    .navigationDestination(for: CompareRoute.self) { CompareView(ids: $0.ids) }
            }
            .tabItem { Label("Sparade", systemImage: "bookmark") }
            .tag(Tab.saved)

            NavigationStack {
                AboutView()
            }
            .tabItem { Label("Om", systemImage: "info.circle") }
            .tag(Tab.about)
        }
        .onChange(of: store.isReady) { _, ready in
            // Används av skärmbildsskriptet i molnbygget: -uiOpen "Linnégatan 20" -uiSection miljo
            guard ready else { return }
            #if DEBUG
            // -uiCompare "Linnégatan 20|Partille:Hagevägen 3"
            if let list = UserDefaults.standard.string(forKey: "uiCompare") {
                let ids = list.split(separator: "|").compactMap { store.address(key: String($0))?.id }
                searchPath.append(CompareRoute(ids: ids))
                return
            }
            if UserDefaults.standard.string(forKey: "uiTab") == "saved" { tab = .saved }
            #endif
            guard let key = UserDefaults.standard.string(forKey: "uiOpen") else { return }
            Task {
                guard let a = await store.addressLoading(key: key) else { Log.write("uiOpen: hittade inte \(key)"); return }
                Log.write("uiOpen: öppnar \(a.label) (\(a.id))")
                searchPath.append(AddressRoute(id: a.id))
            }
        }
        .onChange(of: "\(store.isReady)|\(store.generation)|\(user.saved)", initial: true) {
            guard store.isReady else { return }
            // En adress i en kommun som inte är laddad än finns inte i Göteborg eller Partille.
            PlanWatch.watched = user.watched(store)
        }
        .onChange(of: "\(store.isReady)|\(AppRouter.shared.openKey ?? "")", initial: true) {
            guard store.isReady, let key = AppRouter.shared.openKey else { return }
            AppRouter.shared.openKey = nil
            guard let a = store.address(key: key) else { return }
            tab = .search
            searchPath.append(AddressRoute(id: a.id))
        }
        .sheet(item: $incoming) { job in
            BrfIncomingView(job: job) { id in
                incoming = nil
                tab = .search
                searchPath.append(AddressRoute(id: id))
            }
        }
        .onOpenURL { url in
            // En PDF som delas till appen från till exempel Filer eller Mail.
            if url.isFileURL {
                incoming = BrfJob(source: .file(url))
                return
            }
            // buyerschoice://a<nummer> eller portalens #a<nummer>
            let s = url.absoluteString
            if let r = s.range(of: #"a(\d+)$"#, options: .regularExpression), let n = Int(s[r].dropFirst()), n >= 0 {
                tab = .search
                searchPath.append(AddressRoute(id: n))
            }
        }
    }
}

struct AddressRoute: Hashable { let id: Int }
