//
//  SettingsAboutLink.swift
//  Cutout
//

import SwiftUI

/// A footer's link to the longer story: how something works and what it does with your data.
struct SettingsAboutLink<Extra: View>: View {
    private let title: String
    private let points: [String]
    private let extra: Extra

    @State var isShown = false

    init(_ title: String, points: [String], @ViewBuilder extra: () -> Extra) {
        self.title = title
        self.points = points
        self.extra = extra()
    }

    var body: some View {
        Button("\(title)…") { isShown = true }
            .buttonStyle(.link)
            .font(SettingsMetrics.detailFont)
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .popover(isPresented: $isShown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(SettingsMetrics.sectionTitleFont)
                        .accessibilityAddTraits(.isHeader)

                    ForEach(points, id: \.self) { point in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("•")
                                .accessibilityHidden(true)
                            Text(point)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.system(size: 12))
                    }

                    extra
                }
                .padding(16)
                .frame(width: 360, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
    }
}

extension SettingsAboutLink where Extra == EmptyView {
    init(_ title: String, points: [String]) {
        self.init(title, points: points) { EmptyView() }
    }
}
