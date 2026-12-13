import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    /// Split categories start open, so this holds the ones the user closed.
    @State private var collapsedCategories: Set<String> = []
    @State private var restoredExpansion = false
    @SceneStorage("sd.collapsedCategories") private var collapsedKey = ""

    var body: some View {
        List(selection: $viewModel.selection) {
            Label("All", systemImage: "square.grid.2x2")
                .tag(nil as SidebarSelection?)
            // Groups are section headers, not disclosures: one disclosure level
            // (split categories) keeps the sidebar at most two levels deep.
            ForEach(viewModel.groupedCategories) { group in
                Section {
                    ForEach(group.categories) { category in
                        if category.subcategories.isEmpty {
                            Label(category.name, systemImage: category.icon)
                                .tag(SidebarSelection.category(category.name))
                        } else {
                            DisclosureGroup(isExpanded: categoryBinding(for: category.name)) {
                                ForEach(category.subcategories) { subcategory in
                                    Text(subcategory.name)
                                        .tag(SidebarSelection.subcategory(category: category.name, name: subcategory.name))
                                }
                            } label: {
                                Label(category.name, systemImage: category.icon)
                            }
                        }
                    }
                } header: {
                    Text(group.name)
                }
            }
        }
        .listStyle(.sidebar)
        .onAppear {
            guard !restoredExpansion else { return }
            restoredExpansion = true
            collapsedCategories = Set(collapsedKey.split(separator: ",").map(String.init))
        }
        .onChange(of: collapsedCategories) { _, collapsed in
            collapsedKey = collapsed.sorted().joined(separator: ",")
        }
    }

    private func categoryBinding(for category: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedCategories.contains(category) },
            set: { expanded in
                if expanded {
                    collapsedCategories.remove(category)
                } else {
                    collapsedCategories.insert(category)
                }
            }
        )
    }
}
