import SwiftUI
import WebKit

struct BookmarkItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var urlString: String
    var addedAt: Date = Date()
}

@MainActor
final class CinemaWebViewModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var currentURL: String = ""
    @Published var pageTitle: String = "Arifview"
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var blockedPopupsCount: Int = 0
    @Published var isBlockerReady: Bool = false
    
    weak var webView: WKWebView?
    private var contentRuleList: WKContentRuleList?
    
    override init() {
        super.init()
        compileAdBlockRules()
    }
    
    private func compileAdBlockRules() {
        let blockRulesJSON = """
        [
            {
                "trigger": {
                    "url-filter": ".*(doubleclick|googlesyndication|popads|popcash|adsterra|exoclick|propellerads|juicyads|mgid|taboola|outbrain|adnxs|rubiconproject|pubmatic|criteo|yandex\\\\.ru/ads|mc\\\\.yandex\\\\.ru|adservice\\\\.google|vast|vpaid).*",
                    "load-type": ["third-party"]
                },
                "action": {
                    "type": "block"
                }
            },
            {
                "trigger": {
                    "url-filter": ".*",
                    "resource-type": ["popup"]
                },
                "action": {
                    "type": "block"
                }
            }
        ]
        """
        
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ArifviewAdBlockerRules",
            encodedContentRuleList: blockRulesJSON
        ) { [weak self] ruleList, _ in
            Task { @MainActor in
                guard let self = self, let ruleList = ruleList else { return }
                self.contentRuleList = ruleList
                self.webView?.configuration.userContentController.add(ruleList)
                self.isBlockerReady = true
            }
        }
    }
    
    func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        
        let controller = WKUserContentController()
        let antiPopupJS = """
        window.open = function() { return null; };
        document.addEventListener('click', function(e) {
            let target = e.target.closest('a');
            if (target && target.target === '_blank') {
                target.removeAttribute('target');
            }
        }, true);
        """
        let userScript = WKUserScript(source: antiPopupJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        controller.addUserScript(userScript)
        
        if let ruleList = contentRuleList {
            controller.add(ruleList)
        }
        
        config.userContentController = controller
        return config
    }
    
    func load(input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        var finalURLString = trimmed
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            if trimmed.contains(".") && !trimmed.contains(" ") {
                finalURLString = "https://\(trimmed)"
            } else {
                let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
                finalURLString = "https://duckduckgo.com/?q=\(encoded)"
            }
        }
        
        guard let url = URL(string: finalURLString) else { return }
        webView?.load(URLRequest(url: url))
    }
    
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }
    
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            blockedPopupsCount += 1
        }
        return nil
    }
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() {
            if scheme != "http" && scheme != "https" {
                blockedPopupsCount += 1
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
    
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        updateNavigationState()
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        updateNavigationState()
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        updateNavigationState()
    }
    
    private func updateNavigationState() {
        canGoBack = webView?.canGoBack ?? false
        canGoForward = webView?.canGoForward ?? false
        currentURL = webView?.url?.absoluteString ?? currentURL
        if let title = webView?.title, !title.isEmpty {
            pageTitle = title
        }
    }
}

struct CinemaWebView: UIViewRepresentable {
    @ObservedObject var viewModel: CinemaWebViewModel
    
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: viewModel.makeConfiguration())
        webView.navigationDelegate = viewModel
        webView.uiDelegate = viewModel
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.backgroundColor = .black
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        
        viewModel.webView = webView
        return webView
    }
    
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var vm = CinemaWebViewModel()
    @State private var searchInput: String = ""
    @State private var isPlayerActive: Bool = false
    @State private var isFullscreen: Bool = false
    @State private var bookmarks: [BookmarkItem] = []
    @State private var showAddBookmarkSheet: Bool = false
    @State private var newBookmarkTitle: String = ""
    @State private var newBookmarkURL: String = ""
    
    private let bookmarksStorageKey = "arifview_saved_bookmarks_v1"
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            
            if isPlayerActive {
                playerScreen
            } else {
                homeScreen
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: loadBookmarks)
        .sheet(isPresented: $showAddBookmarkSheet) {
            addBookmarkModal
        }
    }
    
    private var homeScreen: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 12) {
                        Image(systemName: "shield.checkered")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reklam & Pop-up Kalkanı Aktif")
                                .font(.subheadline.bold())
                            Text("Üyeliksiz, tam ekran sinema oynatıcı hazır")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding()
                    .background(Color(white: 0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Film Sitesi veya Arama")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        
                        HStack {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Site adresi girin veya film arayın...", text: $searchInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .onSubmit {
                                    openURL(searchInput)
                                }
                            
                            if !searchInput.isEmpty {
                                Button {
                                    searchInput = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(white: 0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Kayıtlı Filmler ve Kaynaklar")
                                .font(.headline)
                            Spacer()
                            Button {
                                newBookmarkTitle = ""
                                newBookmarkURL = ""
                                showAddBookmarkSheet = true
                            } label: {
                                Label("Ekle", systemImage: "plus.circle.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.red)
                            }
                        }
                        
                        if bookmarks.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "film.stack")
                                    .font(.largeTitle)
                                    .foregroundStyle(.secondary)
                                Text("Henüz kayıtlı film veya kaynak yok")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text("Yukarıdan bir adres açıp yıldız simgesine basarak dublajlı film sayfalarını buraya sabitleyebilirsin.")
                                    .font(.caption)
                                    .foregroundStyle(.gray)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 36)
                            .background(Color(white: 0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            ForEach(bookmarks) { item in
                                HStack {
                                    Button {
                                        openURL(item.urlString)
                                    } label: {
                                        HStack(spacing: 12) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 10)
                                                    .fill(Color.red.opacity(0.2))
                                                    .frame(width: 44, height: 44)
                                                Image(systemName: "play.fill")
                                                    .foregroundStyle(.red)
                                            }
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.title)
                                                    .font(.subheadline.bold())
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(item.urlString)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                    }
                                    
                                    Button(role: .destructive) {
                                        deleteBookmark(item)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.subheadline)
                                            .foregroundStyle(.gray)
                                            .padding(8)
                                    }
                                }
                                .padding(12)
                                .background(Color(white: 0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Arifview")
        }
    }
    
    private var playerScreen: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                if !isFullscreen {
                    HStack(spacing: 10) {
                        Button {
                            isPlayerActive = false
                        } label: {
                            Image(systemName: "house.fill")
                                .padding(8)
                                .background(Color(white: 0.18))
                                .clipShape(Circle())
                        }
                        
                        Text(vm.pageTitle)
                            .font(.caption.bold())
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        
                        HStack(spacing: 4) {
                            Image(systemName: "shield.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                            Text("\(vm.blockedPopupsCount)")
                                .font(.caption2.bold())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(white: 0.15))
                        .clipShape(Capsule())
                        
                        Button {
                            toggleCurrentPageBookmark()
                        } label: {
                            Image(systemName: isCurrentPageBookmarked ? "star.fill" : "star")
                                .foregroundStyle(isCurrentPageBookmarked ? .yellow : .white)
                                .padding(8)
                        }
                        
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isFullscreen = true
                            }
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(8)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(white: 0.08))
                    
                    if vm.isLoading {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .tint(.red)
                    }
                }
                
                CinemaWebView(viewModel: vm)
                    .ignoresSafeArea(edges: isFullscreen ? .all : [])
                
                if !isFullscreen {
                    HStack {
                        Button(action: vm.goBack) {
                            Image(systemName: "chevron.left")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(!vm.canGoBack)
                        
                        Button(action: vm.goForward) {
                            Image(systemName: "chevron.right")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(!vm.canGoForward)
                        
                        Button(action: vm.reload) {
                            Image(systemName: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .font(.body.bold())
                    .padding(.vertical, 12)
                    .background(Color(white: 0.08))
                }
            }
            
            if isFullscreen {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isFullscreen = false
                    }
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.black.opacity(0.65))
                        .clipShape(Circle())
                }
                .padding(.top, 50)
                .padding(.trailing, 16)
            }
        }
    }
    
    private var addBookmarkModal: some View {
        NavigationStack {
            Form {
                Section("Film veya Site Bilgisi") {
                    TextField("Başlık (Örn: Dublajlı Film Arşivi)", text: $newBookmarkTitle)
                    TextField("Adres (Örn: orneksite.com)", text: $newBookmarkURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }
            .navigationTitle("Yeni Kaynak Ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { showAddBookmarkSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        let cleanURL = newBookmarkURL.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanTitle = newBookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanURL.isEmpty else { return }
                        let formattedURL = cleanURL.hasPrefix("http") ? cleanURL : "https://\(cleanURL)"
                        let item = BookmarkItem(title: cleanTitle.isEmpty ? formattedURL : cleanTitle, urlString: formattedURL)
                        bookmarks.insert(item, at: 0)
                        saveBookmarks()
                        showAddBookmarkSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
    
    private var isCurrentPageBookmarked: Bool {
        bookmarks.contains { $0.urlString == vm.currentURL }
    }
    
    private func openURL(_ raw: String) {
        isPlayerActive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            vm.load(input: raw)
        }
    }
    
    private func toggleCurrentPageBookmark() {
        guard !vm.currentURL.isEmpty else { return }
        if let index = bookmarks.firstIndex(where: { $0.urlString == vm.currentURL }) {
            bookmarks.remove(at: index)
        } else {
            let item = BookmarkItem(title: vm.pageTitle, urlString: vm.currentURL)
            bookmarks.insert(item, at: 0)
        }
        saveBookmarks()
    }
    
    private func deleteBookmark(_ item: BookmarkItem) {
        bookmarks.removeAll { $0.id == item.id }
        saveBookmarks()
    }
    
    private func saveBookmarks() {
        if let encoded = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(encoded, forKey: bookmarksStorageKey)
        }
    }
    
    private func loadBookmarks() {
        if let data = UserDefaults.standard.data(forKey: bookmarksStorageKey),
           let decoded = try? JSONDecoder().decode([BookmarkItem].self, from: data) {
            bookmarks = decoded
        }
    }
}
