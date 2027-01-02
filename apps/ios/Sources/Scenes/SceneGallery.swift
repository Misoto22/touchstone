import SwiftUI

#if DEBUG
    /// All of them at once, by `-scenes`, or those that are named after it: `-scenes linting,packing`.
    struct SceneGallery: View {
        private let shown: [Activity] = {
            let named = CommandLine.arguments.firstIndex(of: "-scenes").flatMap { CommandLine.arguments.dropFirst($0 + 1).first } ?? ""
            let some = named.split(separator: ",").compactMap { name in Activity.allCases.first { "\($0)" == name } }
            return some.isEmpty ? Activity.allCases : some
        }()

        var body: some View {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 8)], spacing: 8) {
                    ForEach(shown, id: \.self) { one in
                        ActivityStage(activity: one, share: one == .building ? 0.62 : nil, words: ["Lantern.swift", "Cart.swift", "Checkout.swift", "ExportPage.swift"]).card()
                    }
                }
                .padding(8)
            }
        }
    }
#endif
