import SukoonCore
import SwiftUI

/// You → Appearance → Home Screen widgets: which there are, and how to put one on. iOS lets only the person place them.
struct WidgetsView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Page(title: t("Home Screen widgets", "ويدجت الشاشة الرئيسية", "أدوات الشاشة الرئيسية"), bar: false) {
            Notice(t("A widget isn't an alarm. It can be several minutes behind, so look at its time.",
                     "الويدجت مش منبّه. ممكن يتأخر كام دقيقة، فبص على الوقت اللي عليه.",
                     "الأداة ليست منبّهًا. قد تتأخر عدة دقائق، فانظر إلى وقتها."))
            if app.source.isMadeUp { SmallNote(t("Sample data", "بيانات تجريبية", "بيانات تجريبية")) }
            HStack(alignment: .top, spacing: 12) {
                example(t("Quiet", "هادي", "هادئ"), Look.card, Look.ink)
                example(t("Colour", "ملوّن", "ملوّن"), Look.greenFill, .white)
            }
            Rows(title: t("Home Screen", "الشاشة الرئيسية", "الشاشة الرئيسية")) {
                Row(t("Quiet and Colour", "هادي وملوّن", "هادئ وملوّن"), t("Small, medium", "صغير ووسط", "صغير ومتوسط"))
                Row(t("Number + graph", "رقم ورسم", "رقم ورسم"), t("All sizes", "كل المقاسات", "كل المقاسات"))
                Row(t("Graph", "الرسم", "الرسم"), t("Medium", "وسط", "متوسط"))
                Row(t("Ring and Now", "الحلقة ودلوقتي", "الحلقة والآن"), t("Small", "صغير", "صغير"))
            }
            steps(t("Put one on the Home Screen", "حطه على الشاشة الرئيسية", "أضِفها إلى الشاشة الرئيسية"), [
                t("Hold an empty spot on your Home Screen.", "دوس مطوّلًا على مكان فاضي في الشاشة.", "اضغط مطولًا على مكان فارغ في الشاشة."),
                t("Tap Edit, then Add Widget.", "دوس Edit، وبعدين Add Widget.", "اضغط «تعديل»، ثم «إضافة أداة»."),
                t("Find Sukoon, pick one, tap Add Widget.", "دوّر على سكون، اختار واحد، ودوس Add Widget.", "ابحث عن سكون، واختر أداة، ثم اضغط «إضافة أداة»."),
            ])
            steps(t("On the Lock Screen", "على شاشة القفل", "على شاشة القفل"), [
                t("Hold the Lock Screen, then tap Customise.", "دوس مطوّلًا على شاشة القفل، وبعدين Customise.", "اضغط مطولًا على شاشة القفل، ثم «تخصيص»."),
                t("Tap the row under the clock and pick Sukoon.", "دوس على الصف اللي تحت الساعة واختار سكون.", "اضغط الصف أسفل الساعة واختر سكون."),
            ])
            SmallNote(t("iOS decides how often a widget updates. An old reading turns grey. Widgets show your own readings, never someone you follow.",
                        "iOS هو اللي بيقرر الويدجت يتحدّث كل قد إيه. القراية القديمة بتبقى رمادي. الويدجت بيوريك قراياتك إنت بس، مش اللي بتتابعه.",
                        "يقرر iOS عدد مرات تحديث الأداة. تتحول القراءة القديمة إلى الرمادي. تعرض الأدوات قراءاتك أنت فقط، لا من تتابعه."))
        }
    }

    private func example(_ name: String, _ fill: Color, _ ink: Color) -> some View {
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "124").font(Look.serif(46))
                Text(time(app.now)).font(.footnote)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink).padding(16)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 130)
            .background(fill, in: .rect(cornerRadius: 24))
            Text(name).font(.footnote).foregroundStyle(Look.sub)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Example: \(name)", "مثال: \(name)", "مثال: \(name)"))
    }

    private func steps(_ title: String, _ lines: [String]) -> some View {
        Card(title: title) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                HStack(alignment: .top, spacing: 10) {
                    Tag(grouped(Double(i + 1)))
                    Text(line).font(.subheadline).padding(.top, 4)
                }
                .padding(.vertical, 3).accessibilityElement(children: .combine)
            }
        }
    }
}
