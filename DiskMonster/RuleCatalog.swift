import SwiftUI

struct RuleCatalogButton: View {
    @State private var shown = false
    @State private var search = ""

    private var filtered: [AppRule] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return AppRule.catalog }
        return AppRule.catalog.filter { rule in
            rule.name.localizedCaseInsensitiveContains(query)
                || rule.englishName.localizedCaseInsensitiveContains(query)
                || rule.id.localizedCaseInsensitiveContains(query)
                || rule.ids.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        Button {
            search = ""
            shown = true
        } label: {
            Label(L10n.tr("apps.rules.button"), systemImage: "shield.lefthalf.filled")
        }
        .sheet(isPresented: $shown) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.tr("apps.rules.title")).font(.title3.weight(.semibold))
                        Text(L10n.tr("apps.rules.subtitle", AppRule.catalog.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Close { shown = false }
                }

                TextField(L10n.tr("apps.rules.search"), text: $search)
                    .textFieldStyle(.roundedBorder)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { rule in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center, spacing: 8) {
                                    Text(rule.displayName).font(.headline)
                                    Text(rule.ids.joined(separator: ", "))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if rule.vendor {
                                        Text(L10n.tr("apps.rules.vendor"))
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(Color.orange.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(rule.localizedAdvice)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !rule.preserve.isEmpty {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "lock.shield.fill")
                                            .font(.caption2)
                                            .foregroundStyle(MonsterTheme.mint)
                                        Text("\(L10n.tr("apps.rules.preserve")): \(rule.preserve.joined(separator: " · "))")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10).strokeBorder(MonsterTheme.border, lineWidth: 1)
                            )
                        }
                    }
                }
            }
            .padding(22)
            .frame(width: 560, height: 540)
            .background(MonsterTheme.canvas)
        }
    }
}
