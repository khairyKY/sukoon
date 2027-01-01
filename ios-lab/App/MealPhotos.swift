import PhotosUI
import SukoonCore
import SwiftUI

/// A meal's photo, kept on this iPhone under the meal's own id and deleted with it.
// ponytail: one photo a meal, and not in the backup file; Android keeps several.
enum MealPhotos {
    private static let folder = URL.applicationSupportDirectory.appending(path: "photos")
    private static func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".jpg") }

    static func load(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: file(id).path) }

    /// Drawn again first, so the place inside the original isn't kept.
    @discardableResult static func save(_ photo: UIImage, _ id: UUID) -> Bool {
        guard let data = photo.forGemini else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file(id), options: .atomic)
            return true
        } catch { return false }
    }

    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}

/// The photo on the meal's page, or a way to add one.
struct MealPhotoCard: View {
    let id: UUID
    @State private var photo: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(height: 220).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 22))
                    .accessibilityLabel(t("Photo of this meal", "صورة الأكلة دي", "صورة هذه الوجبة"))
                Button(t("Remove the photo", "شيل الصورة", "إزالة الصورة")) { MealPhotos.remove(id); self.photo = nil }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Look.red).frame(minHeight: 44)
            } else {
                PhotosPicker(selection: $picked, matching: .images) {
                    HStack(spacing: 8) { Icon("ic_camera", 20); Text(t("Add a photo", "ضيف صورة", "إضافة صورة")).font(.subheadline.weight(.semibold)) }.foregroundStyle(Look.green).frame(minHeight: 44)
                }
            }
            if failed { Notice(t("Couldn't keep that photo.", "معرفناش نحفظ الصورة دي.", "تعذّر حفظ هذه الصورة."), fill: Look.notice, ink: Look.noticeInk) }
        }
        .onAppear { photo = MealPhotos.load(id) }
        .onChange(of: picked) {
            guard let picked else { return }
            Task {
                let image = (try? await picked.loadTransferable(type: Data.self)).flatMap { UIImage(data: $0) }
                failed = image.map { !MealPhotos.save($0, id) } ?? true
                photo = MealPhotos.load(id)
                self.picked = nil
            }
        }
    }
}
