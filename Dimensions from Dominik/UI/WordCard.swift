import SwiftUI

/// Detail for one word on the Page: both forms, change type and unit id.
struct WordCard: View {
    let chapter: Chapter
    let item: Int
    let onClose: () -> Void

    private var word: WordItem { chapter.items[item] }

    private var unitID: String {
        chapter.unitIDs.indices.contains(word.unit) ? chapter.unitIDs[word.unit] : "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(word.change.label, systemImage: symbol)
                    .font(.headline)
                    .foregroundStyle(Color(cgColor: Palette.color(for: word.change)))
                Spacer()
                Button("Close", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
            }
            form(title: "Nepalese · 878", text: word.earlier)
            form(title: "Vulgate · 1938", text: word.later)
            Text(unitID)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 320)
        .glassBackgroundEffect()
    }

    private var symbol: String {
        switch word.change {
        case .kept: "equal"
        case .altered: "arrow.left.arrow.right"
        case .added: "plus"
        case .dropped: "minus"
        }
    }

    private func form(title: String, text: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text ?? "—")
                .font(.title2)
                .foregroundStyle(text == nil ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let chapter = Chapter(id: 0, section: 1, number: 1, title: "vedotpatti", unitIDs: ["SS.1.1.0"],
                          items: [WordItem(change: .altered, later: "dhanvantariḥ", earlier: "dhanvantari",
                                           unit: 0, born: 0, died: nil)],
                          counts: ChangeCounts(altered: 1), declaredEarlierWords: 1, declaredLaterWords: 1)
    WordCard(chapter: chapter, item: 0, onClose: {})
}
