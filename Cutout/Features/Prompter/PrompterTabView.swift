import SwiftUI
import Combine

struct PrompterTabView: View {
    let model: IslandModel
    @ObservedObject var prompter: PrompterManager

    var body: some View {
        if prompter.isReading && prompter.hasText {
            PrompterReaderView(model: model, prompter: prompter)
        } else {
            PrompterEditorView(model: model, prompter: prompter)
        }
    }
}

// MARK: - Editor

private struct PrompterEditorView: View {
    let model: IslandModel
    @ObservedObject var prompter: PrompterManager
    @FocusState private var isFocused: Bool

    init(model: IslandModel, prompter: PrompterManager) {
        self.model = model
        self.prompter = prompter
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $prompter.text)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(.white)
                    .tint(.white)
                    .focused($isFocused)
                    .padding(8)

                if prompter.text.isEmpty {
                    Text("Paste your text here, or press Paste below.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .panelCard()
            // The system text editor must use light text on the black island.
            .environment(\.colorScheme, .dark)

            HStack(spacing: 8) {
                PanelChip(title: "Paste", isSelected: !prompter.hasText) {
                    isFocused = false
                    prompter.pasteFromClipboard()
                }

                if !prompter.text.isEmpty {
                    PanelChip(title: "Clear", isSelected: false) { prompter.text = "" }
                }

                Spacer()

                PanelChip(title: "Start reading", isSelected: prompter.hasText) {
                    isFocused = false
                    prompter.startReading()
                }
                .disabled(!prompter.hasText)
                .opacity(prompter.hasText ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onChange(of: isFocused) { _, focused in
            model.holdOpen = focused
        }
        .onDisappear { model.holdOpen = false }
    }
}

// MARK: - Reader

/// Large lines that scroll like synced lyrics. The line at the reading mark is the bright one.
/// The mark sits near the top, so your eyes stay close to the camera.
private struct PrompterReaderView: View {
    let model: IslandModel
    @ObservedObject var prompter: PrompterManager

    /// Scroll position updates are ignored until then, while the view is scrolling itself.
    @State private var ignoreScrollUntil = Date.distantFuture

    private static let readingMark: CGFloat = 0.28
    private static let lineSpacing: CGFloat = 14
    private static let space = "prompter"

    init(model: IslandModel, prompter: PrompterManager) {
        self.model = model
        self.prompter = prompter
    }

    /// The page height is fixed rather than measured, so the lines don't drift while the island resizes.
    private static let scriptHeight: CGFloat = IslandLayout.prompterReadingSize.height - 14 - 6 - 28

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 6) {
                script(height: Self.scriptHeight, proxy: proxy)
                    .frame(height: Self.scriptHeight)

                controls(proxy: proxy)
                    .frame(height: 28)
            }
            .onAppear {
                model.setReadingPin(true)
                scroll(to: prompter.currentIndex, proxy: proxy, animated: false)
            }
            .onDisappear {
                prompter.isPlaying = false
                model.setReadingPin(false)
            }
            .onChange(of: prompter.fontSize) { _, _ in
                scroll(to: prompter.currentIndex, proxy: proxy, animated: false)
            }
            .task(id: prompter.isPlaying) {
                await autoScroll(proxy: proxy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func script(height: CGFloat, proxy: ScrollViewProxy) -> some View {
        let mark = height * Self.readingMark
        let spacing = Self.lineSpacing
        let space = Self.space

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(prompter.lines) { line in
                    let isCurrent = line.id == prompter.currentIndex

                    Text(line.text)
                        .font(.system(size: prompter.fontSize, weight: .bold, design: .rounded))
                        // Every line stays readable. The current one is simply brightest.
                        .foregroundStyle(.white.opacity(isCurrent ? 1 : 0.5))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, line.startsParagraph ? spacing : 0)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            scroll(to: line.id, proxy: proxy, animated: true)
                        }
                        .onGeometryChange(for: Bool.self) { geometry in
                            let frame = geometry.frame(in: .named(space))
                            return frame.minY <= mark + 1 && frame.maxY + spacing > mark + 1
                        } action: { isAtMark in
                            // This is how scrolling by hand moves the highlight.
                            if isAtMark && Date() >= ignoreScrollUntil {
                                prompter.currentIndex = line.id
                            }
                        }
                        .id(line.id)
                        .animation(.easeOut(duration: 0.2), value: isCurrent)
                }
            }
            .padding(.horizontal, 6)
            // Room for the first and last lines to reach the reading mark.
            .padding(.top, mark)
            .padding(.bottom, height - mark)
        }
        .coordinateSpace(.named(space))
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.1),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    private func controls(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 6) {
            PanelChip(title: "Edit", isSelected: false) { prompter.stopReading() }

            PanelIconButton(symbolName: "arrow.counterclockwise", label: "Back to the start") {
                prompter.isPlaying = false
                scroll(to: 0, proxy: proxy, animated: true)
            }

            Spacer()

            PanelIconButton(symbolName: "tortoise.fill", label: "Slower") { prompter.changeSpeed(by: -10) }
            PanelChip(title: prompter.isPlaying ? "Pause" : "Auto-scroll", isSelected: true) {
                let startsOver = !prompter.isPlaying && prompter.currentIndex >= prompter.lines.count - 1
                prompter.togglePlay()
                if startsOver { scroll(to: 0, proxy: proxy, animated: true) }
            }
            PanelIconButton(symbolName: "hare.fill", label: "Faster") { prompter.changeSpeed(by: 10) }
            Text("\(prompter.wordsPerMinute) wpm")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 52, alignment: .leading)

            Spacer()

            PanelIconButton(symbolName: "textformat.size.smaller", label: "Smaller text") {
                changeFontSize(by: -2)
            }
            PanelIconButton(symbolName: "textformat.size.larger", label: "Larger text") {
                changeFontSize(by: 2)
            }
            PanelChip(title: "Close", isSelected: false) {
                prompter.isPlaying = false
                model.close()
            }
        }
    }

    private func changeFontSize(by amount: Double) {
        // Lines move as they change size. That must not count as scrolling.
        ignoreScrollUntil = Date().addingTimeInterval(0.4)
        prompter.changeFontSize(by: amount)
    }

    private func scroll(to index: Int, proxy: ScrollViewProxy, animated: Bool) {
        guard prompter.lines.indices.contains(index) else { return }
        prompter.currentIndex = index
        ignoreScrollUntil = Date().addingTimeInterval(animated ? 0.65 : 0.25)

        let anchor = UnitPoint(x: 0, y: Self.readingMark)
        if animated {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) {
                proxy.scrollTo(index, anchor: anchor)
            }
        } else {
            // Wait a moment so the lines exist at their new size.
            Task {
                proxy.scrollTo(index, anchor: anchor)
            }
        }
    }

    /// Moves down a line at a time, giving longer lines longer. Scrolling by hand carries on from there.
    private func autoScroll(proxy: ScrollViewProxy) async {
        guard prompter.isPlaying else { return }

        while prompter.currentIndex < prompter.lines.count - 1 {
            try? await Task.sleep(for: .seconds(prompter.duration(ofLine: prompter.currentIndex)))
            guard !Task.isCancelled else { return }
            scroll(to: prompter.currentIndex + 1, proxy: proxy, animated: true)
        }

        try? await Task.sleep(for: .seconds(prompter.duration(ofLine: prompter.currentIndex)))
        guard !Task.isCancelled else { return }
        prompter.isPlaying = false
    }
}
