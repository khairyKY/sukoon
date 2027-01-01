import AVFoundation
import PhotosUI
import Speech
import SukoonCore
import SwiftUI

/// The ways into an estimate. Each ends in the same foods on the same plate.
enum EstimateWay: String, Identifiable {
    case camera, library, words
    var id: Self { self }
}

/// Photo or words in, foods out. Nothing is saved here.
struct EstimateInput: View {
    let way: EstimateWay
    /// The photo comes along, to be kept only if the meal is saved.
    let onDone: (Estimate, UIImage?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var ear = Listener()
    @State private var text = ""
    @State private var picked: PhotosPickerItem?
    @State private var shooting = false
    @State private var photo: UIImage?
    @State private var work: Task<Void, Never>?
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        Sheet(title: way == .words ? S("voice_title") : t("Photo of your food", "صورة أكلك", "صورة طعامك")) {
            if way == .words { words } else { pictures }
            if work != nil {
                HStack(spacing: 10) { ProgressView(); Text(S("voice_understanding")).font(.subheadline) }.frame(minHeight: 44)
            }
            if let problem { Notice(problem, fill: Look.notice, ink: Look.noticeInk) }
            SmallNote(way == .words
                ? t("Apple turns your voice into words. The words go to Google's Gemini, with your key.", "أبل بتحوّل صوتك لكلام، والكلام بيروح لـ Gemini بتاع جوجل بمفتاحك.", "تحوّل Apple صوتك إلى كلمات، ثم تُرسل الكلمات إلى Gemini من Google بمفتاحك.")
                : t("The photo goes to Google's Gemini, with your key. Sukoon keeps it on this iPhone if you save the meal.", "الصورة بتروح لـ Gemini بتاع جوجل بمفتاحك. لو حفظت الأكلة، سكون بيسيبها على الأيفون ده.", "تُرسل الصورة إلى Gemini من Google بمفتاحك. إذا حفظت الوجبة، يُبقيها سكون على هذا الآيفون."))
        }
        .presentationDetents([.large])
        .fullScreenCover(isPresented: $shooting) { CameraShot { image in shooting = false; if let image { read(image) } }.ignoresSafeArea() }
        .onChange(of: picked) {
            guard let picked else { return }
            Task {
                guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    problem = t("Couldn't open that photo.", "معرفناش نفتح الصورة دي.", "تعذّر فتح هذه الصورة.")
                    return
                }
                read(image)
            }
        }
        .onChange(of: ear.heard) { if !ear.heard.isEmpty { text = ear.heard } }
        .task {
            #if DEBUG
            if Demo.on { return }
            #endif
            if way == .camera { openCamera() } else if way == .words { ear.start() }
        }
        .onDisappear { ear.stop(); work?.cancel() }
    }

    // MARK: photo

    @ViewBuilder private var pictures: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFill().frame(height: 220).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 22)).accessibilityHidden(true)
        } else { Drawing("meal") }
        SmallNote(t("One plate per photo, from above, with a fork or your hand beside it for size.", "طبق واحد في الصورة، من فوق، وجنبه شوكة أو إيدك عشان الحجم يبان.", "طبق واحد في كل صورة، من الأعلى، وبجانبه شوكة أو يدك ليتضح الحجم."))
        Button(photo == nil ? t("Take a photo", "صوّر", "التقط صورة") : t("Retake", "صوّر تاني", "إعادة التصوير")) { openCamera() }.buttonStyle(BigButton()).disabled(work != nil)
        PhotosPicker(selection: $picked, matching: .images) { Text(t("Choose from your photos", "اختار من صورك", "اختر من صورك")).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48) }.disabled(work != nil)
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { shooting = true }
            else { problem = t("Allow the camera in iPhone Settings, or choose a photo.", "اسمح بالكاميرا من إعدادات الأيفون، أو اختار صورة.", "اسمح بالكاميرا من إعدادات الآيفون، أو اختر صورة.") }
        }
    }

    private func read(_ image: UIImage) {
        photo = image
        ask(system: Estimate.photoPrompt(arabic: arabic), turn: "Estimate the carbohydrates in this meal.", images: image.forGemini.map { [$0] } ?? []) { try Estimate.photo($0) }
    }

    // MARK: words

    @ViewBuilder private var words: some View {
        Card {
            TextField(S("voice_hint"), text: $text, axis: .vertical).lineLimit(3...8).focused($typing).frame(minHeight: 72, alignment: .topLeading)
        }
        .onChange(of: typing) { if typing { ear.stop() } }
        HStack(spacing: 12) {
            RoundButton(icon: ear.on ? "ic_check" : "ic_mic", label: ear.on ? S("voice_done") : S("voice_title"), fill: ear.on ? Look.greenFill : Look.mist, ink: ear.on ? .white : Look.green, size: 60) {
                problem = nil
                if ear.on { ear.stop() } else { typing = false; ear.start(after: text) }
            }
            Text(ear.on ? S("voice_listening_hint") : t("Tap to speak, or type it.", "دوس عشان تتكلم، أو اكتب.", "اضغط للتحدث، أو اكتب.")).font(.subheadline).foregroundStyle(Look.sub)
        }
        if let why = ear.problem { Notice(why, fill: Look.notice, ink: Look.noticeInk) }
        Button(S("voice_use_this")) {
            ear.stop(); typing = false
            ask(system: Estimate.wordsPrompt(arabic: arabic), turn: text, images: []) { try Estimate.words($0, unnamed: S("logbook_type_carb")) }
        }
        .buttonStyle(BigButton()).disabled(work != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: asking

    private func ask(system: String, turn: String, images: [Data], _ parse: @escaping (String) throws -> Estimate) {
        problem = nil
        work?.cancel()
        work = Task {
            do {
                let found = try parse(try await Gemini.reply(turns: [ChatTurn(fromUser: true, text: turn)], system: system, images: images))
                try Task.checkCancellation()
                work = nil
                if found.foods.isEmpty, found.said.isEmpty { problem = S("voice_nothing") } else { onDone(found, photo) }
            } catch {
                guard !Task.isCancelled else { return }
                work = nil
                problem = aiErrorWords(error)
            }
        }
    }
}

extension UIImage {
    /// Small enough to send, and drawn again so the place and time inside the original photo stay here.
    var forGemini: Data? {
        let size = MealPhoto.scaledSize(width: Int(size.width * scale), height: Int(size.height * scale))
        guard size.width > 0, size.height > 0 else { return nil }
        let box = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: box.size, format: format).jpegData(withCompressionQuality: CGFloat(MealPhoto.jpegQuality) / 100) { _ in draw(in: box) }
    }
}

/// The iPhone's own camera screen.
struct CameraShot: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_: UIImagePickerController) { done(nil) }
    }
}

/// Speech to words, in the app's language.
@MainActor
final class Listener: ObservableObject {
    @Published private(set) var on = false
    @Published private(set) var heard = ""
    @Published private(set) var problem: String?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var starting = false

    func start(after said: String = "") {
        guard !on, !starting else { return }
        starting = true
        problem = nil
        Task {
            defer { starting = false }
            let speech = await Self.mayHearSpeech()
            guard speech, await AVAudioApplication.requestRecordPermission() else {
                problem = t("Allow the microphone and speech in iPhone Settings, or type it.", "اسمح بالمايك والكلام من إعدادات الأيفون، أو اكتب.", "اسمح بالميكروفون والتعرف على الكلام من إعدادات الآيفون، أو اكتب.")
                return
            }
            listen(after: said)
        }
    }

    private func listen(after said: String) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: arabic ? "ar-EG" : "en-US")) ?? SFSpeechRecognizer(locale: Locale(identifier: "ar-SA")), recognizer.isAvailable else {
            problem = t("Speech isn't available now. Type it instead.", "الكلام مش شغّال دلوقتي. اكتبه.", "التعرف على الكلام غير متاح الآن. اكتبه.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true)
            let engine = AVAudioEngine(), request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
            Self.feed(engine.inputNode, format, request)
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            on = true
            let before = said.trimmingCharacters(in: .whitespacesAndNewlines)
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let words = result?.bestTranscription.formattedString, ended = error != nil || result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.request === request || self.request == nil else { return }
                    if let words, !words.isEmpty { self.heard = before.isEmpty ? words : before + " " + words }
                    if ended {
                        if self.on, self.heard.isEmpty { self.problem = S("voice_nothing_heard") }
                        self.stop()
                    }
                }
            }
        } catch {
            stop()
            problem = t("Couldn't use the microphone. Type it instead.", "معرفناش نشغّل المايك. اكتبه.", "تعذّر استخدام الميكروفون. اكتبه.")
        }
    }

    /// iOS answers off the main thread.
    nonisolated private static func mayHearSpeech() async -> Bool {
        await withCheckedContinuation { go in SFSpeechRecognizer.requestAuthorization { go.resume(returning: $0 == .authorized) } }
    }

    /// The microphone hands its sound over off the main thread.
    nonisolated private static func feed(_ node: AVAudioInputNode, _ format: AVAudioFormat, _ request: SFSpeechAudioBufferRecognitionRequest) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }

    /// The audio session stays open: closing it here could cut off an alarm that began meanwhile.
    func stop() {
        guard on || engine != nil else { return }
        on = false
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
    }
}

/// The estimate, on the plate and still only an estimate. No dose can be typed until you say these carbs will do.
struct EstimateCard: View {
    @Binding var foods: [EstimatedFood]
    var doubt: String?
    let onAdd: () -> Void
    @State private var fixing: EstimatedFood?

    private var total: Double { foods.reduce(0) { $0 + $1.carbs } }

    var body: some View {
        if let doubt { Notice(doubt) }
        Rows(title: S("food_on_plate"), note: t("Tap a food to fix it", "دوس على الأكلة عشان تعدّلها", "اضغط الطعام لتعديله")) {
            ForEach(foods) { food in
                Button { fixing = food } label: { line(food) }.buttonStyle(.plain)
            }
            Button(action: onAdd) { Row(title: S("food_add_another")) { EmptyView() }.foregroundStyle(Look.green) }.buttonStyle(.plain)
        }
        Card {
            Text(S("entry_carbs")).font(.caption.weight(.semibold)).foregroundStyle(Look.sub)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Its own Text: inside one, "≈ 65" lands the wrong way round in Arabic.
                if foods.contains(where: \.guessed) { Text(verbatim: "≈").font(Look.number(46)) }
                Text(grouped(total.rounded())).font(Look.number(46))
                Text(LogEntry.Kind.carb.unit).foregroundStyle(Look.sub)
            }
            .accessibilityElement(children: .combine)
            if let range = Estimate.range(foods) {
                Text(t("Likely \(whole(range))", "غالبًا \(whole(range))", "على الأرجح \(whole(range))")).font(.subheadline).foregroundStyle(Look.sub)
            }
        }
        Rows {
            Row(title: S("logbook_type_insulin")) {
                HStack(spacing: 6) { Icon("ic_lock", 16); Text(t("Check the carbs first", "راجع الكارب الأول", "راجع الكربوهيدرات أولًا")).font(.footnote) }.foregroundStyle(Look.sub)
            }
        }
        .sheet(item: $fixing) { food in
            FixFood(food: food) { grams in
                guard let i = foods.firstIndex(where: { $0.id == food.id }) else { return }
                if let grams { foods[i].fix(grams) } else { foods.remove(at: i) }
            }
        }
    }

    private func whole(_ range: ClosedRange<Double>) -> String { "\u{2066}\(grouped(range.lowerBound.rounded()))–\(grouped(range.upperBound.rounded()))\u{2069} \(LogEntry.Kind.carb.unit)" }

    private func line(_ food: EstimatedFood) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(food.item.food.name).font(.body.weight(.semibold))
                if food.guessed { Tag(t("Estimate", "تقدير"), fill: Look.notice, ink: Look.noticeInk) }
                if let size = food.portion { Text(size).font(.footnote).foregroundStyle(Look.sub) }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    if food.guessed { Text(verbatim: "≈") }
                    Text(grouped(food.carbs.rounded()))
                    Text(LogEntry.Kind.carb.unit)
                }
                .font(.body.bold()).accessibilityElement(children: .combine)
                if let range = food.range { Text(whole(range)).font(.footnote).foregroundStyle(Look.sub) }
            }
        }
        .multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 60).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// One food's grams put right, or the food taken off.
private struct FixFood: View {
    @Environment(\.dismiss) private var dismiss
    let food: EstimatedFood
    let onDone: (Double?) -> Void
    @State private var grams: Double

    init(food: EstimatedFood, onDone: @escaping (Double?) -> Void) {
        self.food = food
        self.onDone = onDone
        _grams = State(initialValue: food.carbs.rounded())
    }

    var body: some View {
        Sheet(title: food.item.food.name) {
            if let size = food.portion { SmallNote(size) }
            Rows {
                Stepped(title: S("entry_carbs"), value: "\(grouped(grams)) \(LogEntry.Kind.carb.unit)", less: { grams = max(0, grams - 5) }, more: { grams = min(500, grams + 5) })
            }
            Flow {
                ForEach([(0.5, t("Half of it", "نصها", "نصفها")), (1.5, t("Half as much again", "مرة ونص", "مرة ونصف")), (2, t("Double", "الضعف", "الضعف"))], id: \.0) { times, name in
                    Button { grams = min(500, (food.carbs * times).rounded()) } label: { Pill(name, on: grams == (food.carbs * times).rounded()) }.buttonStyle(.plain)
                }
            }
            Button(t("Use \(grouped(grams)) g", "استخدم \(grouped(grams)) جم", "استخدم \(grouped(grams)) غ")) { onDone(grams); dismiss() }.buttonStyle(BigButton())
            Button(S("food_remove", food.item.food.name)) { onDone(nil); dismiss() }.font(.subheadline.weight(.semibold)).foregroundStyle(Look.red).frame(minHeight: 44)
        }
        .presentationDetents([.medium, .large])
    }
}

/// Everything said that isn't this meal: each opens on its own page to check and save. A dose opens empty.
struct SaidRows: View {
    @EnvironmentObject private var app: AppModel
    let said: [VoiceEntry]
    /// Next to a meal, its rapid insulin belongs in the meal's own box: a second way in could log it twice.
    var inMeal = false
    @State private var open: Int?
    @State private var saved: Set<Int> = []
    @State private var before = 0

    var body: some View {
        if !said.isEmpty {
            Rows(title: t("You also said", "وقلت كمان", "وقلت أيضًا"), note: said.contains { $0.type == .insulin || $0.type == .basal } ? t("Type the units yourself: hearing can go wrong.", "اكتب الوحدات بنفسك: السمع ممكن يغلط.", "اكتب الوحدات بنفسك: قد يخطئ السمع.") : nil) {
                ForEach(Array(said.enumerated()), id: \.offset) { i, entry in
                    if inMeal, entry.type == .insulin {
                        IconRow(icon: entry.type.icon, title: entry.type.label, sub: t("Type it in this meal's insulin box", "اكتبها في خانة الأنسولين بتاعة الأكلة دي", "اكتبها في خانة أنسولين هذه الوجبة")) { Text("\(entry.amount.map(amount) ?? "") \(entry.type.unit)") }
                    } else {
                    Button { before = app.entries.count; open = i } label: {
                        IconRow(icon: entry.type.icon, title: entry.type.label, sub: [entry.amount.map { "\(amount($0)) \(entry.type.unit)" }, name(entry)].compactMap { $0 }.joined(separator: " · ")) {
                            if saved.contains(i) { Icon("ic_check", 20).foregroundStyle(Look.green) } else { Text(S("entry_add")).font(.subheadline.weight(.semibold)).foregroundStyle(Look.green) }
                        }
                    }
                    .buttonStyle(.plain).disabled(saved.contains(i))
                    }
                }
            }
            .sheet(isPresented: Binding(get: { open != nil }, set: { if !$0 { close() } })) {
                if let open { page(said[open]).environmentObject(app).environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight) }
            }
        }
    }

    private func close() {
        if let open, app.entries.count > before { saved.insert(open) }
        open = nil
    }

    @ViewBuilder private func page(_ entry: VoiceEntry) -> some View {
        if entry.type == .insulin || entry.type == .basal { EntryView(entry.type) }
        else { EntryView(again: LogEntry(at: Date(), kind: entry.type, value: entry.amount, note: name(entry), treatment: entry.treatment), heard: entry.estimated) }
    }

    private func name(_ entry: VoiceEntry) -> String? {
        guard entry.type == .activity else { return entry.name }
        let kind = ["STRENGTH": "workout_strength", "WALK": "workout_walk", "RUN": "workout_run", "BIKE": "workout_bike", "SWIM": "workout_swim", "HIIT": "workout_hiit", "FOOTBALL": "workout_football", "YOGA": "workout_yoga"][entry.name ?? ""] ?? "workout_other"
        let effort = ["EASY": "effort_easy", "MODERATE": "effort_moderate", "HARD": "effort_hard"][entry.effort ?? ""]
        return ([kind] + [effort].compactMap { $0 }).map { S($0) }.joined(separator: " · ")
    }
}

/// "Say it", from Add: words in, then the meal's plate, or the list of what else was said.
struct SayView: View {
    #if DEBUG
    @State private var found: Estimate? = Demo.screen == "estimate" ? Demo.estimate : nil
    private let way: EstimateWay = Demo.screen == "photo" ? .camera : .words
    #else
    @State private var found: Estimate?
    private let way = EstimateWay.words
    #endif
    var body: some View {
        if let found {
            if found.foods.isEmpty { Sheet(title: S("voice_title")) { SaidRows(said: found.said) } } else { EntryView(estimate: found) }
        } else { EstimateInput(way: way) { estimate, _ in found = estimate } }
    }
}
