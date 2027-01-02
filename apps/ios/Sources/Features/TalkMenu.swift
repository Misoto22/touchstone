import SwiftUI

/// How a list of sessions is put together: by what, in which order, and which of them.
struct TalkMenu: View {
    @Binding var order: TalkOrder
    /// Where the project is the subject of the page, or the titles are always there, some are of no use.
    var groups = TalkOrder.Group.allCases
    var choosesProject = true
    @Environment(AppModel.self) private var app

    var body: some View {
        let talks = app.talks.value?.sessions ?? []
        Menu("View options", systemImage: order.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") {
            Section {
                Picker("Group by", selection: $order.group) { ForEach(groups, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.menu)
                Picker("Sort by", selection: $order.sort) { ForEach(TalkOrder.Sort.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.menu)
            }
            Section {
            Picker("Status", selection: $order.status) {
                Label("Any status", systemImage: "circle.dashed").tag(TalkOrder.Status?.none)
                ForEach(TalkOrder.Status.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            if choosesProject {
                let homes = Set(talks.map(\.project)).map(app.home)
                Picker("Project", selection: $order.project) {
                    Label("All projects", systemImage: "square.stack.3d.up").tag(ProjectChoice.all)
                    ForEach(Set(homes.compactMap { $0?.name }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { name in Label { Text(verbatim: name) } icon: { app.picture(of: name) }.tag(ProjectChoice.one(name)) }
                    if homes.contains(where: { $0 == nil }) { Label("Other folders", systemImage: "folder").tag(ProjectChoice.others) }
                }
                .pickerStyle(.menu)
            }
            let kinds = app.kinds(of: talks)
            if !kinds.isEmpty {
                Picker("Category", selection: $order.kind) {
                    Label("All categories", systemImage: "tag").tag(String?.none)
                    ForEach(kinds, id: \.self) { kind in Label { Text(verbatim: kind) } icon: { Image(systemName: SessionKindLook(kind).symbol) }.tag(Optional(kind)) }
                }
                .pickerStyle(.menu)
                Picker("Side of the project", selection: $order.side) {
                    Label("Both sides", systemImage: "circle.lefthalf.filled").tag(Duty?.none)
                    ForEach(Duty.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
            }
            let machines = app.control.value?.machines.filter { machine in talks.contains { $0.machine == machine.id } } ?? []
            if machines.count > 1 {
                Picker("Machine", selection: $order.machine) {
                    Label("All machines", systemImage: "desktopcomputer").tag(String?.none)
                    ForEach(machines) { Label($0.name, systemImage: "display").tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
            let providers = (app.providers.value ?? []).filter { provider in talks.contains { $0.provider == provider.id } }
            if providers.count > 1 {
                Picker("Provider", selection: $order.provider) {
                    Label("All providers", systemImage: "sparkles").tag(String?.none)
                    ForEach(providers) { Label($0.name, systemImage: "sparkle").tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
            }
            if order.isFiltered {
                Section { Button("Show all", systemImage: "xmark") { order = order.unfiltered } }
            }
        }
    }
}

extension AppModel {
    /// The categories that there are: in the order of the rules, then those that no rule names any more.
    fileprivate func kinds(of talks: [Talk]) -> [String] {
        let there = Set(talks.compactMap(\.kind)), known = conventions.value?.common.kinds.map(\.name) ?? []
        return known.filter(there.contains) + there.subtracting(known).sorted()
    }
}

extension TalkOrder.Group {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .status: "Status and day"
        case .project: "Project"
        case .category: "Category"
        case .side: "Dev and Ops"
        case .machine: "Machine"
        case .provider: "Provider"
        case .none: "Nothing"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .status: "calendar"
        case .project: "square.stack.3d.up"
        case .category: "tag"
        case .side: "circle.lefthalf.filled"
        case .machine: "desktopcomputer"
        case .provider: "sparkles"
        case .none: "list.bullet"
        }
    }
}

extension TalkOrder.Sort {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .latest: "Latest first"
        case .oldest: "Oldest first"
        case .name: "Name"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .latest: "clock"
        case .oldest: "clock.arrow.circlepath"
        case .name: "textformat"
        }
    }
}

extension TalkOrder.Status {
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .asking: "Needs you"
        case .working: "Working"
        case .unread: "Unread"
        case .pull: "With a pull request"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .asking: "hand.raised"
        case .working: "bolt"
        case .unread: "circle.fill"
        case .pull: "arrow.triangle.pull"
        }
    }
}
