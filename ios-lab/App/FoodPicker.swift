import AVFoundation
import Foundation
import SukoonCore
import SwiftUI
import UIKit
import VisionKit

/// Keeps remembered foods on this iPhone and looks up packaged foods.
@MainActor
final class FoodShelf: ObservableObject {
    static let shared = FoodShelf()

    @Published private(set) var mine = MyFoods()
    @Published private(set) var readFailed = false

    private let file = URL.applicationSupportDirectory.appending(path: "my-foods.json")
    private let pictures = NSCache<NSURL, UIImage>()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()
    private lazy var catalog: Result<Data, Error> = Result {
        guard let url = Bundle.main.url(forResource: "dishes", withExtension: "json") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let data = try Data(contentsOf: url)
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              rows.allSatisfy({ $0["en"] is String && $0["per100"] is [Any] })
        else { throw URLError(.cannotParseResponse) }
        return data
    }

    private init() {
        pictures.countLimit = 120
        reload()
    }

    func reload() {
        do {
            let data = try Data(contentsOf: file)
            let read = MyFoods(data: data)
            guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  rows.count == read.all().count, read.all().allSatisfy(validFood)
            else { throw CocoaError(.fileReadCorruptFile) }
            mine = read
            readFailed = false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            mine = MyFoods()
            readFailed = false
        } catch {
            readFailed = true
        }
    }

    func remember(_ item: PlateItem) throws {
        if readFailed { reload() }
        guard !readFailed else { throw CocoaError(.fileReadCorruptFile) }
        var next = mine
        next.remember(item)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try next.encoded()
        try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
        mine = next
    }

    func dishes(_ query: String) throws -> [Food] {
        let dishes = Dishes.search(query, arabic: arabic, data: try catalog.get())
        guard dishes.allSatisfy(validFood) else { throw URLError(.cannotParseResponse) }
        return dishes
    }

    func search(_ query: String, egyptOnly: Bool) async throws -> [Food] {
        let data = try await fetch(OpenFoodFacts.search(query, egyptOnly: egyptOnly))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard json?["hits"] is [Any] else { throw URLError(.cannotParseResponse) }
        return try OpenFoodFacts.parseSearch(data).filter(validFood)
    }

    func lookup(_ code: String) async throws -> OpenFoodFacts.Lookup {
        let data = try await fetch(OpenFoodFacts.lookup(code), allowsMissing: true)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let status = json?["status"]
        let value = (status as? NSNumber)?.intValue ?? (status as? String).flatMap { Int($0) }
        guard let value, value == 0 || (value == 1 && json?["product"] is [String: Any])
        else { throw URLError(.cannotParseResponse) }
        let result = try OpenFoodFacts.parseLookup(data)
        if let food = result.food, !validFood(food) { throw URLError(.cannotParseResponse) }
        return result
    }

    fileprivate func picture(_ address: String) async throws -> UIImage {
        guard let url = URL(string: address), url.scheme == "https", url.user == nil,
              url.password == nil, url.query == nil,
              let host = url.host, ["images.openfoodfacts.org", "static.openfoodfacts.org"].contains(host)
        else { throw URLError(.badURL) }
        if let kept = pictures.object(forKey: url as NSURL) { return kept }
        let data = try await fetch(URLRequest(url: url, timeoutInterval: 8))
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        pictures.setObject(image, forKey: url as NSURL)
        return image
    }

    private func fetch(_ request: URLRequest, allowsMissing: Bool = false) async throws -> Data {
        var request = request
        request.setValue("Sukoon-iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) || (allowsMissing && http.statusCode == 404)
        else { throw URLError(.badServerResponse) }
        return data
    }
}

/// Finds food, then adds the amount you choose to the plate.
@MainActor
struct FoodPicker: View {
    private enum Filter: Hashable { case all, yours, egypt }
    private enum Step: Hashable {
        case scan
        case amount(Food)
        case own(name: String, code: String?)
    }
    private struct Search: Hashable {
        let text: String
        let filter: Filter
        var usesCatalog: Bool { text.utf16.count >= 2 && filter != .yours }
    }
    private enum BarcodeResult {
        case missing(String, String?)
        case offline(String)
    }

    let scanFirst: Bool
    let onAdd: (PlateItem) -> Void
    let onDismiss: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var shelf = FoodShelf.shared
    @FocusState private var searching: Bool
    @State private var path: [Step]
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var result: (Search, Result<[Food], Error>)?
    @State private var localResult: (Search, Result<[Food], Error>)?
    @State private var barcode: String?
    @State private var barcodeResult: BarcodeResult?
    @State private var saveFailed = false
    @State private var didAdd = false

    init(scanFirst: Bool, onAdd: @escaping (PlateItem) -> Void, onDismiss: @escaping () -> Void) {
        self.scanFirst = scanFirst
        self.onAdd = onAdd
        self.onDismiss = onDismiss
        _path = State(initialValue: scanFirst ? [.scan] : [])
    }

    var body: some View {
        let request = Search(text: foodTrim(query), filter: filter)
        NavigationStack(path: $path) {
            Sheet(title: t("Add food", "ضيف أكل", "أضف طعامًا")) {
                searchField
                filters
                results(request)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Step.self, destination: destination)
        }
        .tint(Look.green)
        .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        .presentationDetents([.large])
        .task(id: request) { await search(request) }
        .task(id: barcode) { if let barcode { await lookup(barcode) } }
        .task {
            shelf.reload()
            if !scanFirst && path.isEmpty { searching = true }
        }
        .onChange(of: query) {
            barcode = nil
            barcodeResult = nil
        }
        .onDisappear { if !didAdd { onDismiss() } }
    }

    private var searchField: some View {
        Rows {
            HStack(spacing: 10) {
                Icon("ic_search", 20).foregroundStyle(Look.sub)
                TextField(S("food_search_hint"), text: $query)
                    .focused($searching)
                    .submitLabel(.search)
                    .onSubmit { searching = false }
                    .frame(minHeight: 44)
                RoundButton(icon: "ic_barcode", label: S("food_scan"), fill: Look.mist, ink: Look.green) {
                    open(.scan)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
    }

    private var filters: some View {
        Chips(options: [
            (.all, S("food_filter_all")), (.yours, S("food_filter_yours")), (.egypt, S("food_filter_egypt"))
        ], chosen: $filter)
    }

    @ViewBuilder private func results(_ request: Search) -> some View {
        let yours = request.text.isEmpty ? Array(shelf.mine.all().prefix(30)) : shelf.mine.search(request.text)
        let local = localResult.flatMap { $0.0 == request ? $0.1 : nil }
        let remote = result.flatMap { $0.0 == request ? $0.1 : nil }
        let keys = Set(yours.map(\.key))
        let dishes = foodHits(local).filter { !keys.contains($0.key) }
        let products = foodHits(remote).filter { !keys.contains($0.key) }

        if barcode != nil || (request.usesCatalog && remote == nil) {
            ProgressView().tint(Look.green).frame(maxWidth: .infinity)
        }
        barcodeNotice
        if shelf.readFailed { Notice(foodReadProblem()) }
        if !yours.isEmpty {
            foodRows(yours, title: S(request.text.isEmpty ? "food_your_usual" : "food_filter_yours"), remembered: true)
        }
        if request.usesCatalog {
            if !dishes.isEmpty { foodRows(dishes, title: S("food_home_dishes")) }
            if case .failure? = local {
                Notice(t("Couldn't read home dishes.", "أكلات البيت مش بتفتح.", "تعذّرت قراءة الأطباق المنزلية."))
            }
            if !products.isEmpty { foodRows(products, title: S("food_from_off")) }
            if case .failure? = remote { Notice(S("food_offline")) }
        }
        if !request.text.isEmpty {
            ownLink(S("food_make_own", request.text), name: request.text, code: nil)
        }
        SmallNote(S("food_off_note"))
    }

    @ViewBuilder private var barcodeNotice: some View {
        switch barcodeResult {
        case .missing(let code, let name):
            Notice(name.map { S("food_barcode_no_carbs", $0) } ?? S("food_barcode_missing", code))
            ownLink(S("food_make_own_scanned"), name: name ?? "", code: code)
        case .offline(let code):
            Notice(S("food_offline"))
            ownLink(S("food_make_own_scanned"), name: "", code: code)
        case nil:
            EmptyView()
        }
    }

    private func foodRows(_ foods: [Food], title: String, remembered: Bool = false) -> some View {
        Rows(title: title) {
            ForEach(Array(foods.enumerated()), id: \.offset) { _, food in
                Button { open(.amount(food)) } label: {
                    FoodLine(food: food, title: [food.name, food.brand].compactMap { $0 }.joined(separator: ", "),
                             sub: foodDescription(food, remembered: remembered), pictureSize: 48) {
                        foodPlus
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func ownLink(_ title: String, name: String, code: String?) -> some View {
        Rows {
            Button { open(.own(name: name, code: code)) } label: {
                IconRow(icon: "ic_plus", title: title) { EmptyView() }
            }
            .buttonStyle(.plain)
        }
    }

    private func destination(_ step: Step) -> some View {
        Group {
            switch step {
            case .scan:
                FoodBarcode { code in
                    barcodeResult = nil
                    path.removeLast()
                    barcode = code
                }
            case .amount(let food):
                FoodAmount(food: food, saveFailed: saveFailed, onAdd: add)
            case .own(let name, let code):
                FoodOwnForm(name: name, onLabel: { facts in
                    open(.amount(Food(name: facts.name ?? S("food_label_unnamed"), brand: S("food_label_source"), code: code, per100: facts.per100, servingGrams: facts.servingGrams)))
                }) { title, carbs in
                    let food = Food(name: title, code: code, per100: [carbs, 0, 0, 0, 0, 0], own: true)
                    open(.amount(food))
                }
            }
        }
        .toolbar(.visible, for: .navigationBar)
    }

    private func open(_ step: Step) {
        searching = false
        barcode = nil
        saveFailed = false
        path.append(step)
    }

    private func add(_ item: PlateItem) {
        do {
            try shelf.remember(item)
        } catch {
            saveFailed = true
            return
        }
        didAdd = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onAdd(item)
        dismiss()
    }

    private func search(_ request: Search) async {
        guard request.usesCatalog else {
            result = nil
            localResult = nil
            return
        }
        localResult = (request, Result { try shelf.dishes(request.text) })
        do {
            try await Task.sleep(for: .milliseconds(300))
            let foods = try await shelf.search(request.text, egyptOnly: request.filter == .egypt)
            try Task.checkCancellation()
            result = (request, .success(foods))
        } catch {
            if !Task.isCancelled { result = (request, .failure(error)) }
        }
    }

    private func lookup(_ code: String) async {
        if let food = shelf.mine.byCode(code) {
            open(.amount(food))
            return
        }
        do {
            let found = try await shelf.lookup(code)
            guard !Task.isCancelled, barcode == code else { return }
            if let old = shelf.mine.byCode(code) {
                open(.amount(old))
            } else if var food = found.food {
                food.code = code
                open(.amount(food))
            } else {
                barcodeResult = .missing(code, found.name)
                barcode = nil
            }
        } catch {
            guard !Task.isCancelled, barcode == code else { return }
            barcodeResult = .offline(code)
            barcode = nil
        }
    }
}

/// Chooses how many grams or portions go on the plate.
private struct FoodAmount: View {
    let food: Food
    let saveFailed: Bool
    let onAdd: (PlateItem) -> Void
    @State private var quantity: Double
    @State private var typed = ""
    @State private var inUnits = false

    init(food: Food, saveFailed: Bool, onAdd: @escaping (PlateItem) -> Void) {
        self.food = food
        self.saveFailed = saveFailed
        self.onAdd = onAdd
        let options = portions(food)
        let start = food.own ? 1 : options.first?.amount ?? 100
        _quantity = State(initialValue: food.lastAmount ?? start)
    }

    var body: some View {
        Page(title: "", bar: false) {
            Rows {
                FoodLine(food: food, title: food.name, sub: details, pictureSize: 56, headline: true) { EmptyView() }
            }
            Titled(title: S("food_how_much")) {
                Card { portionChoices }
            }
            Rows { stepper }
            amountField
            nutrition
            if saveFailed {
                Notice(t("Couldn't save this food. Try again.", "الأكل ده ما اتحفظش. جرّب تاني.", "تعذّر حفظ هذا الطعام. حاول مجددًا."))
            }
            Button(S("food_add_to_plate", foodGrams(sums[Food.CARBS]))) {
                onAdd(PlateItem(food: food, amount: quantity))
            }
            .buttonStyle(BigButton())
            .disabled(!ready)
        }
    }

    private var details: String {
        [food.brand, food.packageGrams.map(foodWeight), foodRate(food)].compactMap { $0 }.joined(separator: " · ")
    }
    private var options: [(label: String?, amount: Double)] { portions(food) }
    private var sums: [Double] { food.of(quantity) }
    private var step: Double { food.own ? 0.5 : quantity <= 50 ? 5 : 10 }
    private var ready: Bool { quantity.isFinite && quantity > 0 && sums.allSatisfy(\.isFinite) && (typed.isEmpty || (Double(typed) ?? 0) > 0) }
    private var unitGrams: Double? { food.own ? nil : food.servingGrams ?? food.packageGrams }
    private var unitName: String? {
        guard unitGrams != nil else { return nil }
        return food.servingLabel ?? S(food.servingGrams == nil ? "food_pack_unit" : "food_serving_unit")
    }

    private var portionChoices: some View {
        let choices = options.map { ($0.amount, foodPortionLabel(food, $0.label, $0.amount)) }
        var seen = Set<Double>()
        let unique = choices.filter { seen.insert($0.0).inserted }
        return Pills(options: unique, chosen: Binding(get: {
            unique.first { abs($0.0 - quantity) < 0.01 }?.0 ?? quantity
        }, set: setQuantity))
    }

    private var stepper: some View {
        HStack(spacing: 12) {
            RoundButton(icon: "ic_minus", label: S("food_less"), fill: Look.mist, ink: Look.green) {
                setQuantity(max(step, quantity - step))
            }
            Text(foodAmountText(food, quantity)).font(Look.figure(44))
                .minimumScaleFactor(0.65).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            RoundButton(icon: "ic_plus", label: S("food_more"), fill: Look.mist, ink: Look.green) {
                setQuantity(quantity + step)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var amountField: some View {
        let label = S("food_type_amount")
        return Titled(title: label) {
            Card {
                TextField(label, text: Binding(get: { typed }, set: typeQuantity))
                    .keyboardType(.decimalPad)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(minHeight: 44)
                if let unitName {
                    Pills(options: [(false, S("food_grams_unit")), (true, unitName)], chosen: Binding(
                        get: { inUnits }, set: { inUnits = $0; typed = "" }
                    ))
                } else {
                    SmallNote(S(food.own ? "food_portions_unit" : "food_grams_unit"))
                }
            }
        }
    }

    private var nutrition: some View {
        let carbs = foodGrams(sums[Food.CARBS]) + " " + S("food_carbs_word")
        let rest = food.own ? nil : S("food_rest", foodGrams(sums[1]), foodGrams(sums[3]), grouped(sums[Food.KCAL]))
        return Rows { Row(title: carbs, sub: rest) { EmptyView() } }
    }

    private func setQuantity(_ value: Double) {
        quantity = value
        typed = ""
    }

    private func typeQuantity(_ text: String) {
        typed = foodDigits(text, decimal: true, limit: 6)
        guard let value = Double(typed), value > 0 else { return }
        quantity = value * (inUnits ? unitGrams ?? 1 : 1)
    }
}

/// Enters the carbs for one portion of a food you name.
private struct FoodOwnForm: View {
    let onLabel: (NutritionLabel.Facts) -> Void
    let onNext: (String, Double) -> Void
    @State private var name: String
    @State private var carbs = ""
    @State private var shooting = false
    @State private var reading = false
    @State private var problem: String?

    init(name: String, onLabel: @escaping (NutritionLabel.Facts) -> Void, onNext: @escaping (String, Double) -> Void) {
        _name = State(initialValue: name)
        self.onLabel = onLabel
        self.onNext = onNext
    }

    /// The numbers printed on a package, read off a photo. The next page shows them to check.
    private func read(_ photo: UIImage) {
        guard let jpeg = photo.forGemini else { return }
        reading = true
        problem = nil
        Task {
            defer { reading = false }
            do {
                let reply = try await Gemini.reply(turns: [ChatTurn(fromUser: true, text: "Read this nutrition label.")], system: NutritionLabel.RULES, images: [jpeg])
                if let facts = NutritionLabel.parse(reply) { onLabel(facts) } else { problem = S("food_label_unread") }
            } catch { problem = aiErrorWords(error) }
        }
    }

    var body: some View {
        Page(title: S("food_own_title"), bar: false) {
            if !GeminiKey.value.isEmpty, UIImagePickerController.isSourceTypeAvailable(.camera) {
                Rows {
                    Button { shooting = true } label: {
                        IconRow(icon: "ic_camera", title: S(reading ? "food_label_reading" : "food_label_snap"),
                                sub: t("The photo goes to Google's Gemini", "الصورة بتروح لـ Gemini بتاع جوجل", "تُرسل الصورة إلى Gemini من Google")) { if reading { ProgressView() } }
                    }
                    .buttonStyle(.plain).disabled(reading)
                }
                .fullScreenCover(isPresented: $shooting) { CameraShot { photo in shooting = false; if let photo { read(photo) } }.ignoresSafeArea() }
                if let problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
            }
            Rows {
                TextField(S("food_own_name"), text: $name)
                    .frame(minHeight: 50).padding(.horizontal, 16)
                TextField(S("food_own_carbs"), text: Binding(get: { carbs }, set: {
                    carbs = foodDigits($0, decimal: true, limit: 5)
                }))
                .keyboardType(.decimalPad).frame(minHeight: 50).padding(.horizontal, 16)
            }
            SmallNote(S("food_own_hint"))
            Button(S("food_own_next")) {
                if let grams = Double(carbs) { onNext(foodTrim(name), grams) }
            }
            .buttonStyle(BigButton()).disabled(foodTrim(name).isEmpty || Double(carbs) == nil)
        }
    }
}

/// Reads a barcode with the camera or takes the digits by hand.
@MainActor
private struct FoodBarcode: View {
    let onCode: (String) -> Void
    @State private var code = ""
    @State private var camera = Camera.checking
    @State private var done = false

    private enum Camera { case checking, ready, unavailable }

    var body: some View {
        Page(title: S("food_scan"), bar: false) {
            switch camera {
            case .checking:
                ProgressView().tint(Look.green).frame(maxWidth: .infinity)
            case .ready:
                FoodCamera(onCode: finish, onUnavailable: { camera = .unavailable })
                    .frame(height: 245).clipShape(.rect(cornerRadius: 26))
                SmallNote(S("food_scan_hint"))
            case .unavailable:
                SmallNote(t("Camera unavailable. Type the barcode below.", "الكاميرا مش متاحة. اكتب الباركود تحت.", "الكاميرا غير متاحة. اكتب الباركود أدناه."))
            }
            Rows {
                TextField(t("Barcode", "الباركود", "الباركود"), text: Binding(get: { code }, set: {
                    code = foodDigits($0, decimal: false, limit: 24)
                }))
                .keyboardType(.numberPad).environment(\.layoutDirection, .leftToRight)
                .frame(minHeight: 50).padding(.horizontal, 16)
            }
            Button(t("Look up barcode", "دوّر بالباركود", "ابحث بالباركود")) { finish(code) }
                .buttonStyle(BigButton()).disabled(code.isEmpty)
        }
        .task { await checkCamera() }
    }

    private func checkCamera() async {
        let reason = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String
        guard DataScannerViewController.isSupported, AVCaptureDevice.default(for: .video) != nil,
              let reason, !foodTrim(reason).isEmpty
        else { camera = .unavailable; return }

        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
        default: granted = false
        }
        guard !Task.isCancelled else { return }
        camera = granted && DataScannerViewController.isAvailable ? .ready : .unavailable
    }

    private func finish(_ value: String) {
        guard !done, !value.isEmpty else { return }
        done = true
        onCode(value)
    }
}

/// Hosts VisionKit's live barcode scanner while the camera is visible.
@MainActor
private struct FoodCamera: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onUnavailable: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(onCode: onCode, onUnavailable: onUnavailable)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    /// Starts and stops the camera with the view controller's visibility.
    final class Controller: UIViewController, DataScannerViewControllerDelegate {
        private let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce])],
            recognizesMultipleItems: false, isHighlightingEnabled: true
        )
        private let onCode: (String) -> Void
        private let onUnavailable: () -> Void
        private var done = false

        init(onCode: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) {
            self.onCode = onCode
            self.onUnavailable = onUnavailable
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            scanner.delegate = self
            addChild(scanner)
            let preview = scanner.view!
            preview.frame = view.bounds
            preview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(preview)
            scanner.didMove(toParent: self)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !done else { return }
            do { try scanner.startScanning() }
            catch { unavailable() }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            scanner.stopScanning()
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue else { continue }
                let code = foodDigits(payload, decimal: false, limit: 24)
                guard !code.isEmpty else { continue }
                done = true
                scanner.stopScanning()
                onCode(code)
                return
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            unavailable()
        }

        private func unavailable() {
            guard !done else { return }
            done = true
            scanner.stopScanning()
            onUnavailable()
        }
    }
}

/// Starts a meal with search, barcode scanning, or a food at its last amount.
@MainActor
struct MealStart: View {
    let onSearch: () -> Void
    let onScan: () -> Void
    let onUsual: (PlateItem) -> Void

    @ObservedObject private var shelf = FoodShelf.shared

    var body: some View {
        Rows {
            HStack(spacing: 8) {
                Button(action: onSearch) {
                    HStack(spacing: 10) {
                        Icon("ic_search", 20)
                        Text(S("food_search_hint")).multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Look.sub).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                RoundButton(icon: "ic_barcode", label: S("food_scan"), fill: Look.mist, ink: Look.green, action: onScan)
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
        if shelf.readFailed { Notice(foodReadProblem()) }
        let usual = Array(shelf.mine.all().prefix(5))
        if !usual.isEmpty {
            Rows(title: S("food_your_usual")) {
                ForEach(Array(usual.enumerated()), id: \.offset) { _, food in usualRow(food) }
            }
        }
    }

    private func usualRow(_ food: Food) -> some View {
        let quantity = food.lastAmount ?? (food.own ? 1 : 100)
        let item = PlateItem(food: food, amount: quantity)
        return Button { onUsual(item) } label: {
            FoodLine(food: food, title: food.name, sub: foodAmountText(food, quantity)) {
                Text(foodWeight(item.sums[Food.CARBS])).font(.subheadline).foregroundStyle(Look.sub)
                foodPlus
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(S("food_add_named", food.name))
    }
}

/// Lists the foods on the plate, with removal and optional carb editing.
struct PlateCard: View {
    let plate: [PlateItem]
    let onRemove: (PlateItem) -> Void
    let onAdd: () -> Void
    var onCarbs: ((Int, Double) -> Void)? = nil

    var body: some View {
        Rows(title: S("food_on_plate")) {
            ForEach(Array(plate.enumerated()), id: \.offset) { index, item in line(item, at: index) }
            Button(action: onAdd) {
                Row(title: S("food_add_another")) { EmptyView() }.foregroundStyle(Look.green)
            }
            .buttonStyle(.plain)
        }
    }

    private func line(_ item: PlateItem, at index: Int) -> some View {
        FoodLine(food: item.food, title: item.food.name, sub: foodAmountText(item.food, item.amount)) {
            let grams = item.sums[Food.CARBS]
            if let onCarbs {
                PlateCarbs(name: item.food.name, grams: grams) { onCarbs(index, $0) }
            } else {
                Text(foodWeight(grams)).font(.body.bold())
            }
            RoundButton(icon: "ic_close", label: S("food_remove", item.food.name), ink: Look.sub) { onRemove(item) }
        }
    }
}

/// Edits a single plate item's carb total.
private struct PlateCarbs: View {
    let name: String
    let grams: Double
    let onChange: (Double) -> Void
    @FocusState private var editing: Bool
    @State private var typed = ""

    var body: some View {
        HStack(spacing: 4) {
            TextField(S("food_carbs_word"), text: Binding(get: {
                editing ? typed : foodGrams(grams.rounded())
            }, set: { value in
                typed = foodDigits(value, decimal: true, limit: 5)
                if let parsed = Double(typed) { onChange(parsed) }
            }))
            .focused($editing).keyboardType(.decimalPad)
            .multilineTextAlignment(.center).font(.body.bold())
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: 65, height: 48).background(Look.paper, in: .rect(cornerRadius: 10))
            .accessibilityLabel(name + " · " + S("food_carbs_word"))
            Text(S("food_grams_unit")).font(.footnote).foregroundStyle(Look.sub)
        }
        .onChange(of: editing) {
            if editing { typed = foodDigits(foodGrams(grams.rounded()), decimal: true, limit: 5) }
        }
    }
}

/// Shows a food with its photo when available and an Android food icon otherwise.
@MainActor
private struct FoodLine<Trailing: View>: View {
    let food: Food
    let title: String
    let sub: String
    var pictureSize: CGFloat = 40
    var headline = false
    @ViewBuilder let trailing: Trailing

    @State private var photo: UIImage?
    @State private var photoFailed = false

    var body: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(headline ? Look.serif(24) : .body.weight(.semibold))
                Text(sub).font(.subheadline).foregroundStyle(Look.sub)
                if photoFailed {
                    Text(t("Photo unavailable", "الصورة مش متاحة", "الصورة غير متاحة"))
                        .font(.footnote).foregroundStyle(Look.sub)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 56).contentShape(.rect)
        .task(id: food.imageUrl) {
            photo = nil
            photoFailed = false
            guard let address = food.imageUrl else { return }
            do {
                let image = try await FoodShelf.shared.picture(address)
                if !Task.isCancelled { photo = image }
            } catch {
                if !Task.isCancelled { photoFailed = true }
            }
        }
    }

    private var thumbnail: some View {
        ZStack {
            Look.sand
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Icon("ic_food", pictureSize / 2).foregroundStyle(Look.sub)
            }
        }
        .frame(width: pictureSize, height: pictureSize)
        .clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true)
    }
}

private var foodPlus: some View {
    Icon("ic_plus", 18).foregroundStyle(Look.green).frame(width: 44, height: 44)
        .background(Look.mist, in: .circle)
}

private func foodReadProblem() -> String {
    t("Couldn't read your foods.", "أكلك المحفوظ مش بيفتح.", "تعذّرت قراءة أطعمتك المحفوظة.")
}

private func foodHits(_ result: Result<[Food], Error>?) -> [Food] {
    guard case .success(let foods)? = result else { return [] }
    return foods
}

private func validFood(_ food: Food) -> Bool {
    guard !foodTrim(food.name).isEmpty,
          food.per100.count == 6, food.per100.allSatisfy({ $0.isFinite && $0 >= 0 })
    else { return false }
    return [food.servingGrams, food.packageGrams, food.lastAmount]
        .compactMap { $0 }.allSatisfy { $0.isFinite && $0 > 0 }
}

private func foodDescription(_ food: Food, remembered: Bool) -> String {
    if remembered, let last = food.lastAmount {
        let carbs = foodGrams(food.of(last)[Food.CARBS])
        return foodAmountText(food, last) + " · " + carbs + " " + S("food_carbs_word")
    }
    if let label = food.servingLabel, let serving = food.servingGrams {
        let carbs = foodGrams(food.of(serving)[Food.CARBS])
        return amount(1) + " " + label + " · " + carbs + " " + S("food_carbs_word")
    }
    return foodRate(food)
}

private func foodRate(_ food: Food) -> String {
    S(food.own ? "food_per_portion" : "food_per_100", foodGrams(food.per100[Food.CARBS]))
}

private func foodPortionLabel(_ food: Food, _ label: String?, _ value: Double) -> String {
    if food.own { return foodAmountText(food, value) }
    switch label {
    case "dish": return amount(value / (food.servingGrams ?? value)) + " " + (food.servingLabel ?? "")
    case "serving": return S("food_serving")
    case let label?: return S("food_pack", label)
    case nil: return foodWeight(value)
    }
}

private func foodAmountText(_ food: Food, _ value: Double) -> String {
    food.own ? S("food_portions", amount(value)) : foodWeight(value)
}

private func foodWeight(_ value: Double) -> String {
    foodGrams(value) + " " + foodTrim(S("logbook_unit_grams"))
}

private func foodGrams(_ value: Double) -> String {
    amount(value >= 10 ? value.rounded() : (value * 10).rounded() / 10)
}

private func foodTrim(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func foodDigits(_ text: String, decimal: Bool, limit: Int) -> String {
    var clean = ""
    for character in text {
        if let digit = character.wholeNumberValue, (0...9).contains(digit) {
            clean += String(digit)
        } else if decimal, !clean.contains("."), [".", ",", "٫"].contains(character) {
            clean += "."
        }
        if clean.count == limit { break }
    }
    return clean
}
