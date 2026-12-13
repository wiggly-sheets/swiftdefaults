import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    // Catalog groups start expanded. The defensive `Other` fallback group is
    // deliberately excluded: validated registries never produce it, and if an
    // unvalidated seam setting does, it starts collapsed rather than expanded.
    @State private var expandedGroups: Set<String> = Set(CategoryCatalog.groups)
    /// Split categories start open, so this holds the ones the user closed.
    @State private var collapsedCategories: Set<String> = []

    var body: some View {
        List(selection: $viewModel.selection) {
            Label("All", systemImage: "square.grid.2x2")
                .tag(nil as SidebarSelection?)
            ForEach(viewModel.groupedCategories) { group in
                DisclosureGroup(isExpanded: groupBinding(for: group.name)) {
                    ForEach(group.categories) { category in
                        if category.subcategories.isEmpty {
                            Label(category.name, systemImage: category.icon)
                                .tag(SidebarSelection.category(category.name))
                        } else {
                            DisclosureGroup(isExpanded: categoryBinding(for: category.name)) {
                                ForEach(category.subcategories) { subcategory in
                                    HStack {
                                        Text(subcategory.name)
                                        Spacer()
                                        Text("\(subcategory.count)")
                                            .foregroundStyle(.secondary)
                                    }
                                    .tag(SidebarSelection.subcategory(category: category.name, name: subcategory.name))
                                }
                            } label: {
                                Label(category.name, systemImage: category.icon)
                            }
                        }
                    }
                } label: {
                    Text(group.name)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func groupBinding(for group: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(group) },
            set: { expanded in
                if expanded {
                    expandedGroups.insert(group)
                } else {
                    expandedGroups.remove(group)
                }
            }
        )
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
