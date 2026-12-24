//
//  ExampleAddon.swift
//  Cutout
//
//  The smallest add-on that adds a page to the island: a tab with a counter. It is what to copy for
//  a new add-on, and what the tab support is tried out with. Not part of Addons/, so it isn't
//  published. Build it with Tests/AddonExample/build.sh.
//

import AppKit
import SwiftUI

private final class Counter: ObservableObject {
    @Published var count = 0
}

private struct ExampleTab: View {
    @ObservedObject var counter: Counter

    var body: some View {
        VStack(spacing: 10) {
            Text("\(counter.count)").font(.system(size: 34, weight: .bold, design: .rounded))
            Button("Add one") { counter.count += 1 }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@objc(CutoutExampleAddon)
final class ExampleAddon: NSObject, CutoutAddon {
    private let counter = Counter()

    func start(host: CutoutAddonHost) {}
    func stop() {}
    func settingsPage() -> [[String: Any]] { [] }
    func settingsState() -> [String: Any] { [:] }
    func perform(action: String) {}

    func contributions() -> [[String: Any]] {
        [["slot": AddonContribution.tab, "id": "counter", "title": "Counter", "symbol": "number.circle.fill",
          "width": 420.0, "height": 200.0]]
    }

    func view(for id: String) -> Any? { AnyView(ExampleTab(counter: counter)) }
}
