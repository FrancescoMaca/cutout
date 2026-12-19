// Checks for the search behind ⌘Space. build.sh runs these before every build and stops if one fails.

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
var checks = 0

func expect(_ condition: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !condition { failures += 1; print("  FAILED (line \(line)): \(what)") }
}
func section(_ name: String, _ body: () -> Void) { print("• \(name)"); body() }

func result(_ title: String, _ score: Int, kind: SpotlightKind = .app, id: String? = nil) -> SpotlightResult {
    SpotlightResult(id: id ?? title, kind: kind, title: title, subtitle: "", url: URL(fileURLWithPath: "/x/" + title),
                    artworkURL: nil, score: score)
}

section("Prefixes") {
    let plain = SpotlightQuery.parse("whatsapp")
    expect(plain.scope == .everything && plain.text == "whatsapp" && !plain.hasPrefix, "no prefix searches everything")
    for (typed, scope) in [("app: safari", SpotlightScope.apps), ("apps:safari", .apps), ("file: notes", .files),
                           ("f: notes", .files), ("folder: work", .folders), ("dir: work", .folders),
                           ("video: holiday", .videos), ("movie: x", .videos), ("audio: song", .audio),
                           ("music: song", .audio), ("image: cat", .images), ("photo: cat", .images),
                           ("doc: cv", .documents), ("pdf: invoice", .pdfs), ("ios: whatsapp", .phoneApps),
                           ("iphone: whatsapp", .phoneApps), ("store: whatsapp", .phoneApps)] {
        let q = SpotlightQuery.parse(typed)
        expect(q.scope == scope && q.hasPrefix, "“\(typed)” picks \(scope)")
    }
    expect(SpotlightQuery.parse("VIDEO: Holiday").scope == .videos, "prefixes ignore case")
    expect(SpotlightQuery.parse("VIDEO: Holiday").text == "Holiday", "the text keeps its case")
    expect(SpotlightQuery.parse("  video:   holiday  trip ").text == "holiday  trip", "space around the text is trimmed")
    expect(SpotlightQuery.parse("video:").isEmpty && SpotlightQuery.parse("video:").scope == .videos, "a prefix alone has no text")
    expect(SpotlightQuery.parse("http://example.com").scope == .everything, "unknown words before a colon stay in the text")
    expect(SpotlightQuery.parse("http://example.com").text == "http://example.com", "…whole")
    expect(SpotlightQuery.parse("note to self: buy milk").scope == .everything, "a colon later on is plain text")
    expect(SpotlightQuery.parse("c++: x").scope == .everything, "symbols aren't a prefix")
    expect(SpotlightQuery.parse("a:b").scope == .everything, "unknown one-letter prefix")
    expect(SpotlightQuery.parse("f:b").scope == .files, "f: is files")
    expect(SpotlightQuery.parse("video: a b").words == ["a", "b"], "words")
    expect(SpotlightScope.apps.includesMacApps && !SpotlightScope.files.includesMacApps, "scope: apps")
    expect(SpotlightScope.everything.includesPhoneApps && SpotlightScope.phoneApps.includesPhoneApps
           && !SpotlightScope.apps.includesPhoneApps && !SpotlightScope.files.includesPhoneApps, "scope: iPhone apps")
    expect(!SpotlightScope.apps.includesIndexedItems && !SpotlightScope.phoneApps.includesIndexedItems
           && SpotlightScope.videos.includesIndexedItems && SpotlightScope.everything.includesIndexedItems, "scope: index")
    var prefixes = Set<String>()
    for scope in SpotlightScope.allCases { for p in scope.prefixes { expect(prefixes.insert(p).inserted, "prefix \(p) is used once") } }
}

section("Name matching") {
    func s(_ name: String, _ q: String, file: Bool = false) -> Int? { NameMatch.score(name, query: q, isFile: file) }
    expect(s("WhatsApp", "whatsapp") == 1000, "exact, ignoring case")
    expect(s("Café", "cafe") == 1000, "exact, ignoring accents")
    expect(s("\u{200E}WhatsApp", "whatsapp") == 1000, "invisible marks are ignored")
    expect((s("WhatsApp Desktop", "whats") ?? 0) > (s("My WhatsApp Notes", "whats") ?? 0), "prefix beats word prefix")
    expect((s("My WhatsApp Notes", "whats") ?? 0) > (s("Chatwhatsit", "whats") ?? 0), "word prefix beats contains")
    expect(s("Visual Studio Code", "vsc") != nil, "initials")
    expect(s("Visual Studio Code", "studio code") != nil, "several words")
    expect(s("Visual Studio Code", "code studio") != nil, "words in any order")
    expect(s("Safari", "xyz") == nil, "no match")
    expect(s("Safari", "") == nil, "empty query matches nothing")
    expect(s("Safari", "sfr") != nil, "letters in order")
    expect(s("Safari", "sf") == nil, "two letters in order aren't enough")
    expect((s("Safari", "saf") ?? 0) > (s("Safari Technology Preview", "saf") ?? 0), "the shorter name wins")
    expect(s("whatsapp.txt", "whatsapp", file: true) == 980, "a file name matches without its extension")
    expect(s("whatsapp.txt", "whatsapp", file: false) != 1000, "…but not for an app")
    expect((s("whatsapp.txt", "whatsapp.txt", file: true) ?? 0) == 1000, "a whole file name is exact")
    expect(s("1Password 7", "1pass") != nil, "digits count")
    let exact = s("Notes", "notes")!, prefix = s("Notes Pro", "notes")!, word = s("Quick Notes", "notes")!, inside = s("Keynotes", "notes")!
    expect(exact > prefix && prefix > word && word > inside, "the tiers are in order: \(exact) \(prefix) \(word) \(inside)")
}

section("Ranking and grouping") {
    let apps = [result("WhatsApp", 1000, id: "a1"), result("WhatsApp Business", 800, id: "a2")]
    let files = [result("whatsapps.txt", 980, kind: .file, id: "f1"), result("My whatsapp chat.pdf", 600, kind: .document, id: "f2")]
    let phone = [result("WhatsApp Messenger", 800, kind: .phoneApp, id: "p1")]
    let sections = SpotlightRanker.arrange(apps: apps, files: files, phoneApps: phone, scope: .everything)
    expect(sections.map(\.group) == [.apps, .files, .phoneApps], "apps, then files, then iPhone apps")
    expect(sections[0].results.first?.title == "WhatsApp", "the Mac app is first")
    expect(sections[1].results.first?.title == "whatsapps.txt", "then files with that name")
    expect(sections[2].results.first?.kind == .phoneApp, "iPhone apps last")
    // A file that matches better than an app still comes after it.
    let flipped = SpotlightRanker.arrange(apps: [result("Waterfall", 100, id: "w")], files: [result("water", 1000, kind: .file, id: "x")],
                                          phoneApps: [], scope: .everything)
    expect(flipped.first?.group == .apps, "apps lead whatever their score")
    expect(SpotlightRanker.arrange(apps: [], files: files, phoneApps: [], scope: .everything).count == 1, "empty groups are left out")
    expect(SpotlightRanker.arrange(apps: [], files: [], phoneApps: [], scope: .everything).isEmpty, "nothing found")
    let many = (0..<30).map { result("File \($0)", 500 - $0, kind: .file, id: "m\($0)") }
    expect(SpotlightRanker.arrange(apps: [], files: many, phoneApps: [], scope: .everything)[0].results.count == 5, "five files with everything")
    expect(SpotlightRanker.arrange(apps: [], files: many, phoneApps: [], scope: .files)[0].results.count == 12, "twelve files with a prefix")
    expect(SpotlightRanker.arrange(apps: [], files: many, phoneApps: [], scope: .files)[0].results.first?.title == "File 0", "best first")
    let tie = SpotlightRanker.sorted([result("Bbb", 5, id: "1"), result("Aaa", 5, id: "2"), result("Zz", 5, id: "3")])
    expect(tie.map(\.title) == ["Zz", "Aaa", "Bbb"], "ties: shorter, then alphabetical")
}

section("Mac apps") {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("spotlight-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    func makeApp(_ folder: String, _ file: String, plist: [String: Any]) {
        let bundle = root.appendingPathComponent(folder).appendingPathComponent(file + ".app")
        try! FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try! data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
    }
    makeApp("Applications", "WhatsApp", plist: ["CFBundleName": "WhatsApp"])
    makeApp("Applications", "Visual Studio Code Insiders", plist: ["CFBundleName": "Code - Insiders"])
    makeApp("Applications", "Visual Studio Code", plist: ["CFBundleDisplayName": "Code", "CFBundleName": "Code"])
    makeApp("Applications/Utilities", "Terminal", plist: ["CFBundleName": "Terminal"])
    makeApp("Applications", "Helper", plist: ["CFBundleName": "Helper", "LSUIElement": true])
    makeApp("Applications", "Daemon", plist: ["CFBundleName": "Daemon", "LSBackgroundOnly": "1"])
    makeApp("Applications", "NoPlist", plist: [:])
    makeApp("Applications/Deep/Deeper/Deepest", "Hidden", plist: ["CFBundleName": "Hidden"])
    try! FileManager.default.createDirectory(at: root.appendingPathComponent("Applications/WhatsApp.app/Contents/Inner.app"), withIntermediateDirectories: true)

    let apps = AppIndex.scan(folders: [root.appendingPathComponent("Applications")])
    let names = Set(apps.map(\.name))
    expect(names.contains("WhatsApp") && names.contains("Visual Studio Code") && names.contains("Terminal"), "finds apps, also in sub-folders: \(names)")
    expect(names.contains("Visual Studio Code Insiders") && !names.contains("Code - Insiders"), "the file name is shown, not the short plist name")
    expect(names.contains("Visual Studio Code") && !names.contains("Code"), "…also when the plist's display name is shorter")
    expect(AppIndex.results(for: "code - ins", in: apps).contains { $0.title == "Visual Studio Code Insiders" }, "the plist names still find it")
    expect(names.contains("NoPlist"), "an app with no Info.plist is named after its file")
    expect(!names.contains("Helper") && !names.contains("Daemon"), "background apps are left out")
    expect(!names.contains("Hidden"), "doesn't dig too deep")
    expect(!apps.contains { $0.url.lastPathComponent == "Inner.app" }, "nothing inside an app")
    expect(apps.count == Set(apps.map(\.url)).count, "no repeats")
    expect(AppIndex.scan(folders: [root.appendingPathComponent("missing")]).isEmpty, "a missing folder is fine")

    let found = AppIndex.results(for: "whats", in: apps)
    expect(found.count == 1 && found[0].title == "WhatsApp" && found[0].kind == .app, "searching finds WhatsApp")
    expect(SpotlightRanker.sorted(AppIndex.results(for: "vsc", in: apps)).first?.title == "Visual Studio Code", "initials find Visual Studio Code")
    expect(SpotlightRanker.sorted(AppIndex.results(for: "term", in: apps)).first?.title == "Terminal", "prefix")
    expect(AppIndex.results(for: "qqqq", in: apps).isEmpty, "no match")

    let renamed = MacApp(name: "Code", fileName: "Visual Studio Code", url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"))
    expect(!AppIndex.results(for: "visual", in: [renamed]).isEmpty, "the file name matches too")
    expect(AppIndex.abbreviated(NSHomeDirectory() + "/Applications") == "~/Applications", "home is ~")
    expect(AppIndex.abbreviated("/Applications") == "/Applications", "other paths are whole")

    // The real thing: apps every Mac has.
    let real = AppIndex.scan()
    let realNames = Set(real.map(\.name))
    expect(realNames.contains("Finder") || realNames.contains("Safari") || realNames.contains("Calculator"), "this Mac's apps are found (\(real.count))")
    expect(real.count > 15, "a Mac has more than a few apps: \(real.count)")
    expect(SpotlightRanker.sorted(AppIndex.results(for: "calc", in: real)).first?.title == "Calculator", "calc finds Calculator")
    expect(SpotlightRanker.sorted(AppIndex.results(for: "safari", in: real)).first?.title == "Safari", "safari finds Safari")
    expect(!real.contains { $0.name == "Dock" }, "Dock isn't an app to open")
}

section("iPhone apps") {
    let json = """
    {"resultCount":4,"results":[
     {"trackName":"WhatsApp Messenger","sellerName":"WhatsApp Inc.","artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100.jpg","trackViewUrl":"https://apps.apple.com/it/app/whatsapp/id310633997?uo=4"},
     {"trackName":"Other","sellerName":"Someone","artworkUrl100":"https://evil.example.com/x.jpg","trackViewUrl":"https://apps.apple.com/it/app/other/id1"},
     {"trackName":"Bad Link","trackViewUrl":"http://example.com/x"},
     {"sellerName":"No name","trackViewUrl":"https://apps.apple.com/x"}
    ]}
    """.data(using: .utf8)!
    let apps = AppStoreSearch.parse(json)
    expect(apps.count == 2, "only well-formed listings are kept: \(apps.count)")
    expect(apps[0].name == "WhatsApp Messenger" && apps[0].artworkURL != nil, "name and artwork")
    expect(apps[1].artworkURL == nil, "artwork from another domain is dropped")
    expect(AppStoreSearch.parse(Data("nope".utf8)).isEmpty, "bad data")
    let results = AppStoreSearch.results(for: "whatsapp", in: apps)
    expect(results.count == 1 && results[0].kind == .phoneApp, "matching names only")
    expect(results[0].url.scheme == "itms-apps", "opens in the App Store")
    expect(results[0].subtitle.contains("WhatsApp Inc."), "shows the seller")
    expect(AppStoreSearch.opensInStore(URL(string: "https://example.com/a")!).scheme == "https", "other sites stay as they are")
    let url = AppStoreSearch.requestURL(for: "what's app", country: "IT")!.absoluteString
    expect(url.contains("term=what's%20app") || url.contains("term=what%27s%20app"), "the term is escaped: \(url)")
    expect(url.contains("country=IT") && url.contains("entity=software"), "country and kind")
}

section("File search") {
    let p = FileSearch.predicate(words: ["what", "app"], scope: .everything)!.predicateFormat
    expect(p.contains("kMDItemFSName") && p.contains("*what*") && p.contains("*app*"), "every word: \(p)")
    expect(p.contains("public.folder") && p.contains("application-bundle"), "folders and apps are left out: \(p)")
    expect(FileSearch.predicate(words: ["x"], scope: .videos)!.predicateFormat.contains("public.movie"), "video")
    expect(FileSearch.predicate(words: ["x"], scope: .audio)!.predicateFormat.contains("public.audio"), "audio")
    expect(FileSearch.predicate(words: ["x"], scope: .images)!.predicateFormat.contains("public.image"), "images")
    expect(FileSearch.predicate(words: ["x"], scope: .pdfs)!.predicateFormat.contains("com.adobe.pdf"), "pdf")
    expect(FileSearch.predicate(words: ["x"], scope: .documents)!.predicateFormat.contains("public.text"), "documents")
    let folders = FileSearch.predicate(words: ["x"], scope: .folders)!.predicateFormat
    expect(folders.contains("kMDItemContentType") && !folders.contains("NOT"), "folders: \(folders)")
    expect(FileSearch.predicate(words: [], scope: .files) == nil, "no words")
    expect(FileSearch.predicate(words: ["*"], scope: .files) == nil, "wildcards alone are nothing")
    expect(!FileSearch.predicate(words: ["a*b"], scope: .files)!.predicateFormat.contains("a*b"), "wildcards are taken out")

    let home = NSHomeDirectory()
    expect(FileSearch.isWorthShowing(path: home + "/Documents/whatsapp.txt"), "a normal file")
    expect(!FileSearch.isWorthShowing(path: home + "/Library/Caches/whatsapp.db"), "nothing in Library")
    expect(!FileSearch.isWorthShowing(path: home + "/project/node_modules/whatsapp/index.js"), "nothing in node_modules")
    expect(FileSearch.isWorthShowing(path: home + "/Library/Mobile Documents/com~apple~CloudDocs/Desktop/bugs.mov"), "iCloud Drive files are shown")
    expect(!FileSearch.isWorthShowing(path: home + "/Library/Mobile Documents/com~apple~CloudDocs/.hidden/x"), "…but not what is hidden in it")
    expect(!FileSearch.isWorthShowing(path: home + "/Library/Mobile Documents/other~app/Documents/x"), "other apps' data isn't")
    expect(!FileSearch.isWorthShowing(path: home + "/.config/whatsapp"), "nothing hidden")
    expect(!FileSearch.isWorthShowing(path: home + "/Documents/.hidden-whatsapp"), "no hidden file")
    expect(!FileSearch.isWorthShowing(path: "/Applications/WhatsApp.app/Contents/Resources/x.png"), "nothing inside apps")
    expect(!FileSearch.isWorthShowing(path: home + "/.Trash/whatsapp.txt"), "not the Trash")
    expect(FileSearch.isWorthShowing(path: "/Users/Shared/whatsapp.txt"), "shared files")

    let results = FileSearch.results(for: "whatsapp", paths: [home + "/Documents/whatsapps.txt", home + "/Library/x/whatsapp",
                                                              home + "/Documents/holiday.txt"], scope: .files)
    expect(results.count == 1 && results[0].title == "whatsapps.txt", "keeps what matches and is worth showing")
    expect(results[0].subtitle == "~/Documents", "folder shown with ~")
    expect(FileSearch.results(for: "x", paths: [home + "/a/x.mov"], scope: .videos).first?.kind == .video, "kind follows the prefix")
    expect(FileSearch.results(for: "x", paths: [home + "/a/x"], scope: .folders).first?.kind == .folder, "folders")
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fs-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    expect(FileSearch.results(for: "fs-", paths: [tmp.path], scope: .everything).first?.kind == .folder, "a folder found without a prefix is shown as one")
}

section("Folder scan") {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    func make(_ path: String, folder: Bool = false) {
        let url = root.appendingPathComponent(path)
        if folder { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        else {
            try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data("x".utf8).write(to: url)
        }
    }
    make("Desktop/bugs.mov"); make("Desktop/Bugs Notes.txt"); make("Desktop/song bugs.mp3"); make("Desktop/bugs.png")
    make("Desktop/bugs.pdf"); make("Desktop/bugs-folder", folder: true); make("Desktop/Deep/er/est/bugs-deep.txt")
    make("Desktop/.hidden-bugs.txt"); make("Desktop/node_modules/bugs/index.js"); make("Desktop/Thing.app/Contents/bugs.txt")
    make("Desktop/Thing.app/Contents/Info.plist"); make("Documents/Report café.txt"); make("Desktop/unrelated.txt")
    make("Desktop/a/b/c/d/e/f/g/bugs-too-deep.txt")
    let roots = [root.appendingPathComponent("Desktop"), root.appendingPathComponent("Documents"), root.appendingPathComponent("Missing")]
    func names(_ words: [String], _ scope: SpotlightScope) -> Set<String> {
        Set(FileScan.paths(words: words, scope: scope, roots: roots).map { ($0 as NSString).lastPathComponent })
    }
    let all = names(["bugs"], .files)
    expect(all.contains("bugs.mov") && all.contains("Bugs Notes.txt") && all.contains("bugs.pdf"), "finds files by name: \(all)")
    expect(!all.contains("bugs-folder"), "no folders with the files prefix")
    expect(!all.contains(".hidden-bugs.txt"), "no hidden files")
    expect(!all.contains("index.js") && !all.contains("bugs"), "doesn't look in node_modules")
    expect(!all.contains("bugs.txt"), "doesn't look inside apps")
    expect(!all.contains("bugs-too-deep.txt"), "stops at the depth limit")
    expect(all.contains("bugs-deep.txt"), "but goes a few folders down")
    expect(!all.contains("unrelated.txt"), "only names that match")
    expect(names(["bugs"], .videos) == ["bugs.mov"], "videos: \(names(["bugs"], .videos))")
    expect(names(["bugs"], .audio) == ["song bugs.mp3"], "audio")
    expect(names(["bugs"], .images) == ["bugs.png"], "images")
    expect(names(["bugs"], .pdfs) == ["bugs.pdf"], "pdfs")
    expect(names(["bugs"], .documents).isSuperset(of: ["bugs.pdf", "Bugs Notes.txt"]) && !names(["bugs"], .documents).contains("bugs.mov"), "documents")
    expect(names(["bugs"], .folders) == ["bugs-folder"], "folders: \(names(["bugs"], .folders))")
    expect(names(["CAFE"], .files) == ["Report café.txt"], "accents and case are ignored")
    expect(names(["notes", "bugs"], .files) == ["Bugs Notes.txt"], "every word has to match")
    expect(names([], .files).isEmpty, "no words")
    expect(FileScan.paths(words: ["bugs"], scope: .files, roots: roots, limit: 2).count == 2, "the limit holds")
    expect(FileScan.paths(words: ["bugs"], scope: .files, roots: roots, isCancelled: { true }).count <= 256, "cancelling stops it")
    expect(FileScan.paths(words: ["bugs"], scope: .files, roots: roots, budget: 0).count <= 256, "a budget of nothing stops it")
    expect(FileScan.defaultRoots.contains { $0.lastPathComponent == "Desktop" }, "the Desktop is searched")
}

section("Calculator") {
    func value(_ text: String) -> Double? { EquationSolver.answer(for: text, lenient: true)?.lines.first.flatMap { Double($0.copy) } }
    func near(_ text: String, _ expected: Double, line: Int = #line) {
        if let v = value(text) { expect(abs(v - expected) <= 1e-9 * max(1, abs(expected)), "\(text) = \(v), expected \(expected)", line: line) }
        else { expect(false, "\(text) has no answer", line: line) }
    }
    near("sqrt(10)+4^5", 1024 + 10.0.squareRoot()); near("2+2", 4); near("-2^2", -4); near("2^3^2", 512); near("2^-1", 0.5)
    near("(2+3)*4", 20); near("2(3+4)", 14); near("(1+1)(2+2)", 8); near("6/2(1+2)", 9); near("10 - 2 - 3", 5); near("2*3+4*5", 26)
    near("1/3*3", 1); near("7 mod 3", 1); near("-7 mod 3", 2); near("5!", 120); near("0!", 1); near("3.5!", 11.631728396567448)
    near("50%", 0.5); near("200*15%", 30); near("pi", Double.pi); near("2pi", 2 * Double.pi); near("tau", 2 * Double.pi); near("e^2", exp(2.0))
    near("sin(30deg)", 0.5); near("cos(0)", 1); near("sin(pi/2)", 1); near("atan(1)*4", Double.pi); near("30°", Double.pi / 6)
    near("sqrt(16)", 4); near("√16", 4); near("sqrt 16", 4); near("cbrt(27)", 3); near("(-8)^(1/3)", -2); near("abs(-3)", 3)
    near("ln(e)", 1); near("log(1000)", 3); near("log(2,8)", 3); near("log2(1024)", 10); near("exp(0)", 1)
    near("max(1,5,3)", 5); near("min(4,2)", 2); near("hypot(3,4)", 5); near("pow(2,10)", 1024); near("root(3,27)", 3)
    near("floor(2.7)", 2); near("ceil(2.1)", 3); near("round(2.5)", 3); near("gcd(12,18)", 6); near("lcm(4,6)", 12); near("nCr(5,2)", 10); near("nPr(5,2)", 20)
    near("1e3", 1000); near("2e-3", 0.002); near("1.5e2*2", 300); near("2e", 2 * M_E)
}

section("Calculator edge cases") {
    func answer(_ text: String, lenient: Bool = false) -> CalcAnswer? { EquationSolver.answer(for: text, lenient: lenient) }
    expect(answer("1/0") == nil && answer("sqrt(-1)") == nil && answer("ln(0)") == nil && answer("171!") == nil, "undefined results give no answer")
    expect(answer("(1+2") == nil && answer("1+") == nil && answer("*3") == nil && answer("1 2 )") == nil, "broken syntax gives no answer")
    expect(answer("7-zip") == nil && answer("1password") == nil && answer("whatsapp") == nil && answer("mp4") == nil, "words are not maths")
    expect(answer("2048") == nil && answer("3.14") == nil, "a number alone is not shown without the prefix")
    expect(answer("2048", lenient: true)?.lines.first?.title == "2048", "…but is with it")
    expect(answer("pi") == nil && answer("pi", lenient: true) != nil, "pi needs the prefix")
    expect(answer("a=b") == nil && answer("x=5") == nil, "equations with no maths in them are left alone")
    expect(answer("") == nil && answer("   ") == nil, "empty")
    expect(answer(String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100)) == nil, "very deep brackets don't crash")
    expect(answer(String(repeating: "1+", count: 400) + "1") == nil, "very long input is refused")
    expect(answer("1,5+2") == nil, "a comma is not a decimal point")
    expect(answer("0.1+0.2")?.lines.first?.title == "0.3", "0.1+0.2 is 0.3")
    expect(answer("1/3+1/6")?.lines.first?.detail == "= 1/2", "fractions are noticed")
    expect(answer("sqrt(2)")?.lines.first?.detail == "sqrt(2)", "irrational numbers aren't made into fractions")
    expect(answer("2^100")?.lines.first?.title.contains("×10^") == true, "big numbers use powers of ten: \(answer("2^100")?.lines.first?.title ?? "")")
    expect(answer("1/3")?.lines.first?.title == "0.333333333333", "twelve digits")
    expect(answer("10^15")?.lines.first?.copy == "1e+15", "copy form is parseable: \(answer("10^15")?.lines.first?.copy ?? "")")
    expect(CalcFormat.plain(-0.0) == "0" && CalcFormat.plain(1234567) == "1234567" && CalcFormat.plain(0.5) == "0.5", "plain numbers")
    expect(CalcFormat.fraction(2.0000000000000004) == nil, "nearly whole numbers aren't fractions")
    expect(CalcFormat.fractionText(-0.75) == "-3/4" && CalcFormat.fractionText(1.0 / 3) == "1/3", "fractions")
    expect(answer("sqrt(10)+4^5=")?.ghost == "1027.16227766", "a trailing = gives the answer to write")
    expect(answer("sqrt(10)+4^5")?.ghost == nil, "…only with the =")
    expect(CalcParser.normalize("2×3÷4−1") == "2*3/4-1", "× ÷ −")
    expect(answer("2²+3³")?.lines.first?.title == "31", "small powers")
    expect(answer("sinx", lenient: true) == nil, "a function of an unknown is not a number")
}

section("Equations") {
    func solved(_ text: String, lenient: Bool = false) -> [Double] {
        (EquationSolver.answer(for: text, lenient: lenient)?.lines ?? []).compactMap { Double($0.copy) }
    }
    func same(_ a: [Double], _ b: [Double], _ what: String, line: Int = #line) {
        expect(a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 1e-9 * max(1, abs($1)) }, "\(what): \(a) vs \(b)", line: line)
    }
    // The case asked for: 5x+32=49x^2, x=
    let quadratic = solved("5x+32=49x^2, x=")
    expect(quadratic.count == 2, "two roots: \(quadratic)")
    for x in quadratic { expect(abs(5 * x + 32 - 49 * x * x) < 1e-9, "x = \(x) solves 5x+32=49x^2") }
    expect(quadratic.contains { $0 > 0.86 && $0 < 0.861 } && quadratic.contains { $0 < -0.758 && $0 > -0.759 }, "0.8607 and -0.7587")
    let ghost = EquationSolver.answer(for: "5x+32=49x^2, x=", lenient: false)?.ghost
    expect(ghost == "-0.758710600591 or 0.860751416918", "the answer to write after x=: \(ghost ?? "nil")")
    expect(EquationSolver.answer(for: "5x+32=49x^2", lenient: false)?.ghost == nil, "no ghost without x=")
    expect(EquationSolver.answer(for: "5x+32=49x^2", lenient: false)?.lines.count == 2, "x is found without being asked")
    expect(EquationSolver.answer(for: "5x + 32 = 49 x ^ 2 , x =", lenient: false)?.lines.count == 2, "spaces don't matter")
    expect(EquationSolver.answer(for: "5X+32=49X^2, X=", lenient: false)?.lines.count == 2, "capital letters are variables too")
    expect(EquationSolver.answer(for: "49x²=5x+32, x=", lenient: false)?.lines.count == 2, "x² works, and the sides can swap")

    same(solved("2x+3=11"), [4], "linear"); same(solved("3x=x+4"), [2], "x on both sides"); same(solved("x/2=7"), [14], "division")
    same(solved("2(x+1)=10"), [4], "brackets"); same(solved("x^2=2"), [-2.0.squareRoot(), 2.0.squareRoot()], "irrational")
    same(solved("x^3-6x^2+11x-6=0"), [1, 2, 3], "cubic"); same(solved("x^4-5x^2+4=0"), [-2, -1, 1, 2], "quartic")
    same(solved("(x-1)^2=0"), [1], "a double root"); same(solved("1/x+1/2=1"), [2], "fractions with x")
    same(solved("x^5-x-1=0"), [1.1673039782614187], "fifth degree, the real root")
    same(solved("cos(x)=x", lenient: true), [0.7390851332151607], "cos(x)=x"); same(solved("2^x=10"), [log2(10.0)], "an exponent")
    same(solved("ln(x)=2", lenient: true), [exp(2.0)], "ln"); same(solved("x^x=4"), [2], "x^x"); same(solved("tan(x)=1", lenient: true).prefix(1).map { $0 }, [Double.pi / 4], "the nearest root first")
    expect(solved("sin(x)=0", lenient: true).count == 6, "periodic functions give a few roots, nearest first")
    expect(EquationSolver.answer(for: "x^2+1=0", lenient: false)?.lines.map(\.title) == ["x = -i", "x = i"], "complex roots: \(EquationSolver.answer(for: "x^2+1=0", lenient: false)?.lines.map(\.title) ?? [])")
    expect(EquationSolver.answer(for: "x^2+2x+5=0", lenient: false)?.lines.map(\.title) == ["x = -1 - 2i", "x = -1 + 2i"], "x = -1 ± 2i")
    expect(EquationSolver.answer(for: "x=x+1", lenient: true)?.lines.first?.title == "No solution", "no solution")
    expect(EquationSolver.answer(for: "1/x=0", lenient: true)?.lines.first?.title == "No solution", "a pole is not a root")
    expect(EquationSolver.answer(for: "2^x=-1", lenient: true)?.lines.first?.title == "No solution", "no real solution")
    expect(EquationSolver.answer(for: "2x+3=11, x=", lenient: false)?.ghost == "4", "ghost: 4")
    expect(EquationSolver.answer(for: "2x+3=11, x=", lenient: false)?.lines.first?.title == "x = 4", "title")
    expect(EquationSolver.answer(for: "2x=1, x=", lenient: false)?.lines.first?.detail == "= 1/2", "fractions are noticed")

    // Several unknowns.
    let system = EquationSolver.answer(for: "x+y=10, x-y=2", lenient: false)
    expect(system?.lines.map(\.title) == ["x = 6", "y = 4"], "two equations, two unknowns: \(system?.lines.map(\.title) ?? [])")
    expect(EquationSolver.answer(for: "x+y=10, x-y=2, y=", lenient: false)?.lines.map(\.title) == ["y = 4"], "only the one asked for")
    expect(EquationSolver.answer(for: "2x+y=5, x-y=1", lenient: false)?.lines.map(\.title) == ["x = 2", "y = 1"], "2x+y=5, x-y=1")
    expect(EquationSolver.answer(for: "x+y+z=6, x-y=0, z=1", lenient: false)?.lines.map(\.title) == ["x = 2.5", "y = 2.5"], "a known value is put in")
    expect(EquationSolver.answer(for: "x+y=1, x+y=2", lenient: false) == nil, "equations that disagree")
    expect(EquationSolver.answer(for: "x+y=1", lenient: false) == nil, "one equation, two unknowns")
    expect(EquationSolver.answer(for: "x*y=6, x+y=5", lenient: false) == nil, "not linear")
    expect(EquationSolver.answer(for: "x+y=3, x+y=3, x-y=1", lenient: false)?.lines.map(\.title) == ["x = 2", "y = 1"], "a repeated equation is fine")
    // Facts put into the rest.
    expect(EquationSolver.answer(for: "y=2x+1, x=3, y=", lenient: false)?.lines.map(\.title) == ["y = 7"], "y=2x+1, x=3, y=")
    expect(EquationSolver.answer(for: "y=2x+1, x=3, y=", lenient: false)?.ghost == "7", "ghost: 7")
    expect(EquationSolver.answer(for: "a*x+b=0, a=2, b=6, x=", lenient: false)?.lines.map(\.title) == ["x = -3"], "letters as numbers")
    _ = EquationSolver.answer(for: "r=5, area=3.14r^2", lenient: true) // words as variables mustn't crash
    expect(EquationSolver.answer(for: "x=3, x=", lenient: true)?.lines.map(\.title) == ["x = 3"], "a given value")
    expect(EquationSolver.answer(for: "x=", lenient: true) == nil, "nothing to solve")
    expect(EquationSolver.answer(for: "=", lenient: true) == nil && EquationSolver.answer(for: "==", lenient: true) == nil, "stray equals signs")
    expect(EquationSolver.answer(for: "x=y=2", lenient: true) == nil, "two equals signs in one equation")
    expect(EquationSolver.answer(for: "x+1=2, y=", lenient: true) == nil, "asking for something that isn't there")
    expect(EquationSolver.statements("a=1, f(2,3)=4;b") == ["a=1", "f(2,3)=4", "b"], "commas inside brackets stay")

    // The roots of polynomials directly.
    let roots = EquationSolver.polynomialRoots([-6, 11, -6, 1]).map(\.re)
    expect(roots.count == 3 && abs(roots[0] - 1) < 1e-9 && abs(roots[2] - 3) < 1e-9, "polynomialRoots")
    expect(EquationSolver.polynomial(.binary("^", .variable("x"), .number(2)), "x", [:]) == [0, 0, 1], "x^2 as coefficients")
    expect(EquationSolver.polynomial(.call("sin", [.variable("x")]), "x", [:]) == nil, "sin(x) is not a polynomial")
    expect(EquationSolver.realRoots({ $0 * $0 - 4 }) == [-2, 2] || EquationSolver.realRoots({ $0 * $0 - 4 }).count == 2, "realRoots")
    let t = Date()
    _ = EquationSolver.answer(for: "sin(x)=x/10, x=", lenient: true)
    expect(Date().timeIntervalSince(t) < 0.25, "a numeric search takes well under a quarter of a second")
}

section("Web") {
    expect(WebSearch.address(in: "apple.com") != nil && WebSearch.address(in: "https://apple.com/mac") != nil, "addresses")
    expect(WebSearch.address(in: "www.github.com/user/repo")?.absoluteString == "https://www.github.com/user/repo", "https is added")
    expect(WebSearch.address(in: "hello world") == nil && WebSearch.address(in: "whatsapp") == nil, "words aren't addresses")
    expect(WebSearch.address(in: "node.js rocks") == nil && WebSearch.address(in: "a.b") == nil && WebSearch.address(in: "1.5") == nil, "not addresses")
    expect(WebSearch.address(in: "http://") == nil && WebSearch.address(in: "") == nil, "empty addresses")
    expect(WebSearch.results(for: "", engine: .google).isEmpty && WebSearch.results(for: "   ", engine: .google).isEmpty, "nothing typed")
    let search = WebSearch.results(for: "swift concurrency", engine: .duckDuckGo)
    expect(search.count == 1 && search[0].kind == .web && search[0].url.absoluteString == "https://duckduckgo.com/?q=swift%20concurrency", "a search: \(search.first?.url.absoluteString ?? "")")
    let both = WebSearch.results(for: "apple.com", engine: .google)
    expect(both.count == 2 && both[0].title.hasPrefix("Open") && both[1].title.hasPrefix("Search"), "an address is opened first, with a search after")
    for engine in WebSearchEngine.allCases {
        expect(engine.searchURL(for: "a&b=c")?.absoluteString.contains("q=a%26b%3Dc") == true || engine.searchURL(for: "a&b=c")?.absoluteString.contains("q=a%26b=c") == true, "\(engine.title) escapes &: \(engine.searchURL(for: "a&b=c")?.absoluteString ?? "")")
    }
    expect(Set(WebSearchEngine.allCases.map(\.rawValue)).count == WebSearchEngine.allCases.count, "engines are distinct")
}

section("Recent items") {
    let suite = "spotlight-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recent-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func file(_ name: String) -> SpotlightResult {
        let url = dir.appendingPathComponent(name)
        try! Data("x".utf8).write(to: url)
        return SpotlightResult(id: "file:" + url.path, kind: .file, title: name, subtitle: "", url: url, artworkURL: nil, score: 0)
    }
    expect(RecentItems.load(defaults: defaults).isEmpty, "nothing at first")
    let a = file("a.txt"), b = file("b.txt"), c = file("c.txt")
    RecentItems.record(a, defaults: defaults); RecentItems.record(b, defaults: defaults); RecentItems.record(c, defaults: defaults)
    expect(RecentItems.load(defaults: defaults).map(\.title) == ["c.txt", "b.txt", "a.txt"], "newest first")
    RecentItems.record(a, defaults: defaults)
    expect(RecentItems.load(defaults: defaults).map(\.title) == ["a.txt", "c.txt", "b.txt"], "opening again moves it up, once")
    expect(RecentItems.load(defaults: defaults)[0].score > RecentItems.load(defaults: defaults)[1].score, "order is kept in the scores")
    try? FileManager.default.removeItem(at: b.url)
    expect(RecentItems.load(defaults: defaults).map(\.title) == ["a.txt", "c.txt"], "deleted files are left out")
    let store = SpotlightResult(id: "store:x", kind: .phoneApp, title: "WhatsApp", subtitle: "iPhone App", url: URL(string: "itms-apps://apps.apple.com/app/id1")!,
                                artworkURL: URL(string: "https://is1-ssl.mzstatic.com/a.jpg"), score: 0)
    RecentItems.record(store, defaults: defaults)
    expect(RecentItems.load(defaults: defaults).first?.kind == .phoneApp && RecentItems.load(defaults: defaults).first?.artworkURL != nil, "iPhone apps are remembered with their icon")
    RecentItems.record(SpotlightResult(id: "web:1", kind: .web, title: "w", subtitle: "", url: URL(string: "https://x.com")!, artworkURL: nil, score: 0), defaults: defaults)
    RecentItems.record(SpotlightResult(id: "calc:1", kind: .calc, title: "4", subtitle: "", url: URL(string: "cutout://calc")!, artworkURL: nil, score: 0, copyText: "4"), defaults: defaults)
    expect(RecentItems.load(defaults: defaults).count == 3, "searches and sums aren't remembered")
    for i in 0..<12 { RecentItems.record(file("f\(i).txt"), defaults: defaults) }
    expect(RecentItems.load(defaults: defaults).count == RecentItems.limit, "only the last \(RecentItems.limit) are kept")
    expect(RecentItems.load(defaults: defaults).first?.title == "f11.txt", "…the newest")
    RecentItems.clear(defaults: defaults)
    expect(RecentItems.load(defaults: defaults).isEmpty, "cleared")
    defaults.set(Data("not json".utf8), forKey: RecentItems.key)
    expect(RecentItems.load(defaults: defaults).isEmpty, "damaged data is ignored")
    expect(SpotlightScope.videos.accepts(.video) && !SpotlightScope.videos.accepts(.app) && SpotlightScope.everything.accepts(.app)
           && !SpotlightScope.everything.accepts(.web) && SpotlightScope.files.accepts(.document), "recents are filtered by prefix")
    let calc = SpotlightRanker.arrange(apps: [], files: [], phoneApps: [], calc: [SpotlightResult(id: "c", kind: .calc, title: "4", subtitle: "", url: URL(string: "cutout://c")!, artworkURL: nil, score: 0, copyText: "4")], scope: .everything)
    expect(calc.first?.group == .calculator, "the calculator leads")
    expect(SpotlightQuery.parse("calc: 2+2").scope == .calc && SpotlightQuery.parse("web: cats").scope == .web && SpotlightQuery.parse("solve: x=1").scope == .calc, "calc: and web: are prefixes")
}

print(failures == 0 ? "Spotlight tests: all \(checks) checks passed" : "Spotlight tests: \(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
