//
//  Routing.swift
//  Cutout
//
//  Where sound goes. A node editor and a matrix show the same routes, and a panel beside them
//  edits whichever route or channel is selected. Single click inspects, double click or
//  Option-click switches a route on or off, right click has the rest.
//

import AppKit
import SwiftUI

/// What both views draw.
struct RoutingModel {
    var sources: [String]
    var buses: [String]
    var outputs: [String]
    var defaultOutput: String?

    @MainActor
    init(engine: AudioEngine) {
        let config = engine.config
        var apps = Set(engine.apps.filter { $0.isPlaying }.map(\.endpoint))
        apps.formUnion(config.strips.keys.filter { $0.hasPrefix("app:") })
        apps.formUnion(config.connections.map(\.from).filter { $0.hasPrefix("app:") })
        let appList = apps.sorted { engine.name(of: $0).lowercased() < engine.name(of: $1).lowercased() }
        let inputs = engine.inputs.filter { !$0.isPrivate }.map { Endpoint.input($0.uid) }
        sources = appList + inputs + config.clips.map { Endpoint.clip($0.id) }
        buses = config.buses.map { Endpoint.bus($0.id) }
        outputs = engine.outputs.filter { !$0.isPrivate }.map { Endpoint.device($0.uid) }
        defaultOutput = engine.defaultOutputUID.map { Endpoint.device($0) }
    }

    /// Everything that can send, buses included.
    var senders: [String] { sources + buses }
    var receivers: [String] { buses + outputs }
}

extension AudioEngine {
    /// A name that tells two same-named devices apart: the second one is "Name (2)".
    func routingName(_ endpoint: String, among list: [String]) -> String {
        let base = name(of: endpoint)
        let same = list.filter { name(of: $0) == base }
        guard same.count > 1, let index = same.firstIndex(of: endpoint) else { return base }
        return "\(base) (\(index + 1))"
    }

    /// The cable between two things, counting "the default output" as the device it is.
    func cable(from: String, to: String) -> Connection? {
        config.connections.first { c in
            c.from == from && (c.to == to || (c.to == Endpoint.defaultOutput && to == defaultOutputUID.map { Endpoint.device($0) }))
        }
    }

    /// True when nothing sends this somewhere on purpose, so it plays on the Mac's output.
    func playsOnDefault(_ endpoint: String) -> Bool {
        if endpoint.hasPrefix("in:") { return false }   // a microphone is only heard when sent somewhere
        return !config.connections.contains { $0.from == endpoint && $0.enabled }
    }
}

struct RoutingSelection: Equatable {
    var cable: UUID?
    var node: String?
}

struct RoutingView: View {
    @ObservedObject var engine: AudioEngine
    @AppStorage("audioRoutingMode") private var mode = "nodes"
    @AppStorage("audioRoutingInspector") private var showInspector = true
    @State private var fitRequest = 0
    @State private var selection = RoutingSelection()
    @State private var message: String?
    @State private var newBus = false
    @State private var busName = ""

    var body: some View {
        let model = RoutingModel(engine: engine)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $mode) {
                    Label("Graph", systemImage: "point.topleft.down.to.point.bottomright.curvepath").tag("nodes")
                    Label("Matrix", systemImage: "square.grid.3x3").tag("matrix")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                legend
                Spacer()
                if mode == "nodes" {
                    Button { UserDefaults.standard.set("{}", forKey: "audioNodeY"); fitRequest += 1 } label: { Label("Auto Layout", systemImage: "wand.and.stars") }
                        .help("Put every channel back in its column, in order, and fit the view")
                }
                Button { newBus = true } label: { Label("New Mix Bus", systemImage: "plus") }
                    .help("A mix bus combines several sources into one, to send on together")
                Button { withAnimation(.easeOut(duration: 0.18)) { showInspector.toggle() } } label: { Label("Show Inspector", systemImage: "sidebar.right") }
                    .help(showInspector ? "Hide the inspector" : "Show the inspector")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            HStack(spacing: 0) {
                Group {
                    if model.sources.isEmpty && model.buses.isEmpty {
                        EmptyState(symbol: "point.3.connected.trianglepath.dotted", title: "Nothing to route yet", message: "Play something, or connect a microphone, and it shows up here.")
                    } else if mode == "nodes" {
                        NodeEditor(engine: engine, model: model, selection: $selection, message: $message, fitRequest: fitRequest)
                    } else {
                        MatrixEditor(engine: engine, model: model, selection: $selection, message: $message)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let message {
                        Banner(text: message, symbol: "exclamationmark.triangle.fill", tint: MX.warn).padding(12).shadow(radius: 6)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .task(id: message) { try? await Task.sleep(for: .seconds(4)); if self.message == message { withAnimation { self.message = nil } } }
                    }
                }
                if showInspector {
                    Divider()
                    RoutingInspector(engine: engine, selection: $selection).frame(width: 290)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: message)
        .alert("New Mix Bus", isPresented: $newBus) {
            TextField("Name", text: $busName)
            Button("Create") {
                let name = busName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { engine.edit { $0.buses.append(Bus(id: UUID().uuidString, name: name)) } }
                busName = ""
            }
            Button("Cancel", role: .cancel) { busName = "" }
        } message: { Text("Several sources can be sent to a bus, and the bus sent on to outputs as one.") }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem(MX.blue, "Enabled", dashed: false)
            legendItem(.secondary, "Disabled", dashed: true)
            legendItem(.secondary, "Default", dashed: false, faint: true)
            legendItem(MX.purple, "Bus", dashed: false)
        }
        .font(.system(size: 10)).foregroundStyle(.secondary)
    }

    private func legendItem(_ color: Color, _ text: String, dashed: Bool, faint: Bool = false) -> some View {
        HStack(spacing: 4) {
            Circle().strokeBorder(color.opacity(faint ? 0.6 : 1), style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [2, 2] : []))
                .background(Circle().fill(dashed ? .clear : color.opacity(faint ? 0.35 : 1))).frame(width: 9, height: 9)
            Text(text)
        }
    }
}

// MARK: Inspector

struct RoutingInspector: View {
    @ObservedObject var engine: AudioEngine
    @Binding var selection: RoutingSelection
    @State private var showHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let id = selection.cable, let c = engine.config.connections.first(where: { $0.id == id }) {
                    Text("Route").font(MX.sectionFont)
                    HStack(spacing: 6) {
                        ChannelIcon(engine: engine, endpoint: c.from, size: 22)
                        Text(engine.name(of: c.from)).lineLimit(1)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        ChannelIcon(engine: engine, endpoint: c.to, size: 22)
                        Text(engine.name(of: c.to)).lineLimit(1)
                    }.font(MX.labelFont)
                    RouteEditor(engine: engine, connectionID: id, showSource: false, expanded: true)
                        .id(id)
                        .padding(12).mixerGroup()
                } else if let node = selection.node {
                    HStack(spacing: 8) {
                        ChannelIcon(engine: engine, endpoint: node, size: 30)
                        Text(engine.name(of: node)).font(MX.sectionFont)
                    }
                    if let busID = Endpoint.value(node, prefix: "bus:"), let bus = engine.config.buses.first(where: { $0.id == busID }) {
                        TextField("Name", text: Binding(get: { bus.name }, set: { v in engine.edit { c in if let i = c.buses.firstIndex(where: { $0.id == busID }) { c.buses[i].name = v } } }))
                            .textFieldStyle(.roundedBorder)
                        Button("Delete Bus", role: .destructive) { engine.removeBus(busID); selection = RoutingSelection() }.controlSize(.small)
                    }
                    let out = engine.routes(from: node)
                    let into = engine.incoming(to: node)
                    if out.isEmpty && into.isEmpty {
                        Text(engine.playsOnDefault(node) ? "Plays on the System Output because nothing is sent anywhere on purpose." : "Not sent anywhere. Drag from its right edge to an output, or double-click a cell in the matrix.")
                            .font(MX.detailFont).foregroundStyle(.secondary)
                    }
                    if !out.isEmpty {
                        Text("SENDS TO").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                        ForEach(out) { RouteEditor(engine: engine, connectionID: $0.id, showSource: false).padding(10).mixerGroup() }
                    }
                    if !into.isEmpty {
                        Text("RECEIVES").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                        ForEach(into) { RouteEditor(engine: engine, connectionID: $0.id, showSource: true).padding(10).mixerGroup() }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Routes").font(MX.sectionFont)
                            Spacer()
                            Button { showHelp = true } label: { Image(systemName: "questionmark.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("How routing works")
                                .popover(isPresented: $showHelp, arrowEdge: .bottom) {
                                    VStack(alignment: .leading, spacing: 10) {
                                        hint("hand.tap", "Click a route or a channel to inspect it.")
                                        hint("hand.tap.fill", "Double-click, or Option-click, to switch a route on or off. Switching off keeps its settings.")
                                        hint("cursorarrow.click.2", "Right-click for the rest, including Delete.")
                                        hint("arrow.right.circle", "Drag from a channel's right edge to connect it.")
                                        hint("plus.magnifyingglass", "Pinch or use the zoom controls to zoom the graph.")
                                    }.padding(14).frame(width: 280)
                                }
                        }
                        Text("Select a route or a channel to see and edit it.").font(MX.detailFont).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
    }

    private func hint(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(text).font(MX.detailFont).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Shared interaction

@MainActor
func handleCellActivation(engine: AudioEngine, from: String, to: String, message: Binding<String?>) {
    if let problem = engine.connectionProblem(from: from, to: to) { message.wrappedValue = problem; return }
    let dest = engine.cable(from: from, to: to) == nil ? to : (engine.cable(from: from, to: to)?.to ?? to)
    engine.toggleRoute(from: from, to: dest)
}

// MARK: Matrix

struct MatrixEditor: View {
    @ObservedObject var engine: AudioEngine
    let model: RoutingModel
    @Binding var selection: RoutingSelection
    @Binding var message: String?
    @State private var hoverRow: String?
    @State private var hoverColumn: String?

    private let cell: CGFloat = 40
    private let colW: CGFloat = 84

    /// A bus is one object: the same name in a row and a column, lit together.
    private func related(_ endpoint: String) -> Bool { hoverRow == endpoint || hoverColumn == endpoint }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Color.clear.frame(width: 220, height: 70)
                    ForEach(model.receivers, id: \.self) { to in header(to) }
                }
                ForEach(section("Sources", model.sources.filter { $0.hasPrefix("app:") }, "Applications"), id: \.self) { row($0) }
                ForEach(section("Sources", model.sources.filter { !$0.hasPrefix("app:") }, "Inputs and Sounds"), id: \.self) { row($0) }
                ForEach(section("Buses", model.buses, "Buses"), id: \.self) { row($0) }
            }
            .padding(16)
        }
    }

    /// Group titles are rows of their own.
    private func section(_ key: String, _ list: [String], _ title: String) -> [String] {
        list.isEmpty ? [] : ["§" + title] + list
    }

    @ViewBuilder
    private func row(_ from: String) -> some View {
        if from.hasPrefix("§") {
            GridRow {
                Text(from.dropFirst().uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                    .frame(width: 220, alignment: .leading).padding(.top, 8)
                ForEach(model.receivers, id: \.self) { _ in Color.clear.frame(width: colW, height: 1) }
            }
        } else {
            GridRow {
                HStack(spacing: 8) {
                    ChannelIcon(engine: engine, endpoint: from, size: 24)
                    Text(engine.name(of: from)).font(MX.labelFont).lineLimit(1)
                    Spacer(minLength: 0)
                    if from.hasPrefix("in:") && engine.routes(from: from).isEmpty { Image(systemName: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.tertiary).help("Not routed. A microphone is only heard when it is sent somewhere.") }
                }
                .frame(width: 220, height: cell, alignment: .leading)
                .padding(.horizontal, 6)
                .background(related(from) || selection.node == from ? MX.blue.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onTapGesture { selection = RoutingSelection(cable: nil, node: from) }
                .onHover { hoverRow = $0 ? from : nil }
                .contextMenu {
                    if let id = Endpoint.value(from, prefix: "bus:") { Button("Delete Bus", role: .destructive) { engine.removeBus(id) } }
                    if !engine.routes(from: from).isEmpty { Button("Disconnect All Routes") { engine.disconnectAll(from) } }
                }

                ForEach(model.receivers, id: \.self) { to in cellView(from, to) }
            }
        }
    }

    private func header(_ to: String) -> some View {
        VStack(spacing: 4) {
            ChannelIcon(engine: engine, endpoint: to, size: 26)
            Text(engine.routingName(to, among: model.receivers)).font(.system(size: 10, weight: .medium)).lineLimit(2).multilineTextAlignment(.center).help(engine.name(of: to))
            if to == model.defaultOutput { StatusPill(text: "Default", color: MX.blue) }
        }
        .padding(.horizontal, 4)
        .frame(width: colW, height: 70, alignment: .top)
        .background(related(to) ? MX.fillStrong : .clear, in: RoundedRectangle(cornerRadius: 8))
        .onHover { hoverColumn = $0 ? to : nil }
        .contextMenu {
            if let id = Endpoint.value(to, prefix: "bus:") { Button("Delete Bus", role: .destructive) { engine.removeBus(id) } }
            if !engine.incoming(to: to).isEmpty { Button("Disconnect All Routes") { engine.disconnectAll(to) } }
        }
    }

    @ViewBuilder
    private func cellView(_ from: String, _ to: String) -> some View {
        let cable = engine.cable(from: from, to: to)
        let blocked = from == to ? "Can't send to itself" : (cable == nil ? engine.connectionProblem(from: from, to: to) : nil)
        let implicit = cable == nil && to == model.defaultOutput && engine.playsOnDefault(from)
        let hovered = hoverRow == from && hoverColumn == to
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill((hoverRow == from || hoverColumn == to) ? MX.fillStrong : MX.fill)
            if let cable {
                if cable.enabled {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(cable.mute ? MX.warn : MX.blue).frame(width: 22, height: 22)
                        .overlay { Image(systemName: cable.mute ? "speaker.slash.fill" : "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(width: 22, height: 22)
                }
                if selection.cable == cable.id { RoundedRectangle(cornerRadius: 8).stroke(MX.blue, lineWidth: 2).frame(width: 30, height: 30) }
            } else if implicit {
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            } else if blocked != nil {
                Image(systemName: "nosign").font(.system(size: 10)).foregroundStyle(.quaternary)
            } else if hovered {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: colW, height: cell)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { handleCellActivation(engine: engine, from: from, to: to, message: $message); select(from, to) }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.option) { handleCellActivation(engine: engine, from: from, to: to, message: $message); select(from, to) }
            else { select(from, to) }
        }
        .contextMenu {
            if let cable {
                Button(cable.enabled ? "Switch Off" : "Switch On") { engine.toggleRoute(from: from, to: cable.to) }
                Button(cable.mute ? "Unmute Route" : "Mute Route") { engine.edit { c in if let i = c.connections.firstIndex(where: { $0.id == cable.id }) { c.connections[i].mute.toggle() } } }
                Divider()
                Button("Delete Route", role: .destructive) { engine.removeRoute(cable.id); selection = RoutingSelection() }
            } else if blocked == nil {
                Button("Connect") { handleCellActivation(engine: engine, from: from, to: to, message: $message) }
            } else if let blocked { Text(blocked) }
        }
        .help(cable != nil ? "\(engine.name(of: from)) to \(engine.name(of: to)). Double-click to switch off or on." : (blocked ?? (implicit ? "Plays here by default. Double-click to send it here on purpose." : "Double-click to connect.")))
    }

    private func select(_ from: String, _ to: String) {
        if let cable = engine.cable(from: from, to: to) { selection = RoutingSelection(cable: cable.id, node: nil) }
        else { selection = RoutingSelection(cable: nil, node: from) }
    }
}

// MARK: Nodes

struct EdgeShape: Shape {
    var from: CGPoint
    var to: CGPoint
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        let dx = max(abs(to.x - from.x) * 0.5, 40)
        p.addCurve(to: to, control1: CGPoint(x: from.x + dx, y: from.y), control2: CGPoint(x: to.x - dx, y: to.y))
        return p
    }
}

struct NodeEditor: View {
    @ObservedObject var engine: AudioEngine
    let model: RoutingModel
    @Binding var selection: RoutingSelection
    @Binding var message: String?
    var fitRequest = 0
    @State private var zoom: CGFloat = 1
    @State private var pinchBase: CGFloat?
    @AppStorage("audioNodeY") private var positionsJSON = "{}"

    @State private var dragFrom: String?          // a connection being drawn from a port
    @State private var dragPoint: CGPoint = .zero
    @State private var movingNode: String?        // a node being carried
    @State private var carry: CGSize = .zero
    @State private var movingCable: UUID?         // a cable's far end being carried
    @State private var hoveredReceiver: String?

    private let nodeW: CGFloat = 196, nodeH: CGFloat = 50, gap: CGFloat = 12, top: CGFloat = 36

    private var positions: [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: Data(positionsJSON.utf8))) ?? [:]
    }

    private func savePositions(_ new: [String: Double]) {
        if let data = try? JSONEncoder().encode(new), let text = String(data: data, encoding: .utf8) { positionsJSON = text }
    }

    private func columnX(_ endpoint: String, width: CGFloat) -> CGFloat {
        if model.sources.contains(endpoint) { return 20 }
        if model.buses.contains(endpoint) { return max((width - nodeW) / 2, 20 + nodeW + 50) }
        return max(width - nodeW - 20, 20 + nodeW * 2 + 140)
    }

    private func frames(width: CGFloat) -> [String: CGRect] {
        var result: [String: CGRect] = [:]
        let saved = positions
        for list in [model.sources, model.buses, model.outputs] {
            for (i, endpoint) in list.enumerated() {
                let y = saved[endpoint].map { CGFloat($0) } ?? (top + CGFloat(i) * (nodeH + gap))
                result[endpoint] = CGRect(x: columnX(endpoint, width: width), y: y, width: nodeW, height: nodeH)
            }
        }
        if let movingNode, let rect = result[movingNode] { result[movingNode] = rect.offsetBy(dx: carry.width, dy: carry.height) }
        return result
    }

    private func height(_ frames: [String: CGRect]) -> CGFloat {
        (frames.values.map(\.maxY).max() ?? 0) + 40
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width / zoom, 20 + nodeW * 3 + 200)
            let frames = frames(width: width)
            let size = CGSize(width: width, height: max(height(frames), proxy.size.height))
            let path = relatedPath()
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    DotGrid().allowsHitTesting(false)
                    Color.clear.contentShape(Rectangle()).onTapGesture { selection = RoutingSelection() }
                    columnTitles(frames)
                    // Default routes first, so real ones draw over them.
                    ForEach(model.senders.filter { engine.playsOnDefault($0) && !$0.hasPrefix("in:") }, id: \.self) { from in
                        if let a = frames[from], let defaultOut = model.defaultOutput, let b = frames[defaultOut] {
                            EdgeShape(from: CGPoint(x: a.maxX, y: a.midY), to: CGPoint(x: b.minX, y: b.midY))
                                .stroke(Color.secondary.opacity(path.active && !path.nodes.contains(from) ? 0.08 : 0.3), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.5, 5]))
                                .allowsHitTesting(false)
                        }
                    }
                    ForEach(engine.config.connections) { c in edge(c, frames, dim: path.active && !path.edges.contains(c.id)) }
                    if let dragFrom, let a = frames[dragFrom] {
                        EdgeShape(from: CGPoint(x: a.maxX, y: a.midY), to: dragPoint)
                            .stroke(MX.blue.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [5, 4])).allowsHitTesting(false)
                    }
                    if let id = selection.cable, let c = engine.config.connections.first(where: { $0.id == id }), let handle = endHandle(c, frames) { handle }
                    ForEach(model.senders + model.outputs.filter { !model.senders.contains($0) }, id: \.self) { endpoint in
                        if let rect = frames[endpoint] { node(endpoint, rect, frames, width: width, dim: path.active && !path.nodes.contains(endpoint)) }
                    }
                }
                .frame(width: size.width, height: size.height)
                .coordinateSpace(name: "canvas")
                .scaleEffect(zoom, anchor: .topLeading)
                .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
            }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    if pinchBase == nil { pinchBase = zoom }
                    zoom = min(max((pinchBase ?? 1) * value.magnification, 0.4), 2)
                }
                .onEnded { _ in pinchBase = nil })
            .overlay(alignment: .bottomTrailing) { zoomControls(fit: { fit(frames, proxy.size) }) }
            .onChange(of: fitRequest) { fit(frames, proxy.size) }
            .onAppear { DispatchQueue.main.async { fit(frames, proxy.size) } }
        }
    }

    private func fit(_ frames: [String: CGRect], _ viewport: CGSize) {
        let content = CGSize(width: (frames.values.map(\.maxX).max() ?? 0) + 40, height: height(frames))
        let value = min(viewport.width / max(content.width, 1), viewport.height / max(content.height, 1), 1)
        withAnimation(.easeOut(duration: 0.2)) { zoom = min(max(value, 0.4), 1) }
    }

    private func zoomControls(fit: @escaping () -> Void) -> some View {
        HStack(spacing: 2) {
            Button { withAnimation(.easeOut(duration: 0.15)) { zoom = max(zoom - 0.1, 0.4) } } label: { Image(systemName: "minus") }
                .help("Zoom out")
            Text("\(Int((zoom * 100).rounded()))%").font(.system(size: 11).monospacedDigit()).frame(width: 40)
            Button { withAnimation(.easeOut(duration: 0.15)) { zoom = min(zoom + 0.1, 2) } } label: { Image(systemName: "plus") }
                .help("Zoom in")
            Divider().frame(height: 14).padding(.horizontal, 2)
            Button("Fit", action: fit).help("Fit everything in the view")
        }
        .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 10).frame(height: 26)
        .background(.regularMaterial, in: Capsule())
        .padding(12)
    }

    /// What a selection touches: following the sound forwards and backwards through buses.
    private func relatedPath() -> (active: Bool, nodes: Set<String>, edges: Set<UUID>) {
        var seeds: [String] = []
        if let id = selection.cable, let c = engine.config.connections.first(where: { $0.id == id }) { seeds = [c.from, c.to] }
        else if let node = selection.node { seeds = [node] }
        guard !seeds.isEmpty else { return (false, [], []) }
        let all = engine.config.connections
        func resolved(_ e: String) -> String { e == Endpoint.defaultOutput ? (model.defaultOutput ?? e) : e }
        var nodes = Set(seeds.map(resolved)), edges = Set<UUID>()
        var forward = seeds, backward = seeds
        while let current = forward.popLast() {
            for c in all where c.from == current { edges.insert(c.id); if nodes.insert(resolved(c.to)).inserted { forward.append(c.to) } }
        }
        while let current = backward.popLast() {
            for c in all where resolved(c.to) == resolved(current) { edges.insert(c.id); if nodes.insert(c.from).inserted { backward.append(c.from) } }
        }
        if let id = selection.cable { edges.insert(id) }
        return (true, nodes, edges)
    }

    private func columnTitles(_ frames: [String: CGRect]) -> some View {
        ZStack(alignment: .topLeading) {
            title("SOURCES", at: 20)
            if let x = model.buses.first.flatMap({ frames[$0]?.minX }) { title("BUSES", at: x, color: MX.purple) }
            title("OUTPUTS", at: model.outputs.first.flatMap { frames[$0]?.minX } ?? 600)
        }
    }

    private func title(_ text: String, at x: CGFloat, color: Color = .secondary) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(color).position(x: x + 40, y: 16)
    }

    // MARK: Cables

    private func point(_ c: Connection, _ frames: [String: CGRect]) -> (CGPoint, CGPoint)? {
        let toKey = c.to == Endpoint.defaultOutput ? (model.defaultOutput ?? c.to) : c.to
        guard let a = frames[c.from], let b = frames[toKey] else { return nil }
        return (CGPoint(x: a.maxX, y: a.midY), CGPoint(x: b.minX, y: b.midY))
    }

    @ViewBuilder
    private func edge(_ c: Connection, _ frames: [String: CGRect], dim: Bool = false) -> some View {
        if let (start, rawEnd) = point(c, frames) {
            let end = movingCable == c.id ? dragPoint : rawEnd
            let shape = EdgeShape(from: start, to: end)
            let selected = selection.cable == c.id
            let color: Color = c.enabled ? (c.mute ? MX.warn : MX.blue) : .secondary
            ZStack {
                if selected { shape.stroke(.white.opacity(0.25), lineWidth: 8) }
                shape.stroke(color.opacity(dim ? 0.18 : (c.enabled ? 0.95 : 0.7)), style: StrokeStyle(lineWidth: selected ? 3.5 : 2.5, dash: c.enabled ? [] : [5, 5]))
                if selected {
                    let dx = max(abs(end.x - start.x) * 0.5, 40)
                    Text(routeLabel(c)).font(.system(size: 10, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .position(x: (start.x + 3 * (start.x + dx) + 3 * (end.x - dx) + end.x) / 8, y: (start.y + end.y) / 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                Color.white.opacity(0.001).contentShape(shape.path(in: .zero).strokedPath(StrokeStyle(lineWidth: 16)))
                    .onTapGesture(count: 2) { engine.toggleRoute(from: c.from, to: c.to); selection = RoutingSelection(cable: c.id, node: nil) }
                    .onTapGesture {
                        if NSEvent.modifierFlags.contains(.option) { engine.toggleRoute(from: c.from, to: c.to) }
                        selection = RoutingSelection(cable: c.id, node: nil)
                    }
                    .contextMenu { cableMenu(c) }
                    .help("\(engine.name(of: c.from)) to \(engine.name(of: c.to)). Drag the dot at its end to send it somewhere else.")
            }
        }
    }

    private func routeLabel(_ c: Connection) -> String {
        var parts = [String(format: "%+.0f dB", c.gainDB)]
        if c.delayMs > 0 { parts.append("\(Int(c.delayMs)) ms") }
        if c.mute { parts.append("muted") } else if !c.enabled { parts.append("disabled") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func cableMenu(_ c: Connection) -> some View {
        Button(c.enabled ? "Switch Off" : "Switch On") { engine.toggleRoute(from: c.from, to: c.to) }
        Button(c.mute ? "Unmute Route" : "Mute Route") { engine.edit { cfg in if let i = cfg.connections.firstIndex(where: { $0.id == c.id }) { cfg.connections[i].mute.toggle() } } }
        Menu("Send To") {
            ForEach(model.receivers.filter { $0 != c.from && $0 != c.to }, id: \.self) { target in
                Button(engine.name(of: target)) { if let problem = engine.moveRoute(c.id, to: target) { message = problem } }
            }
        }
        Divider()
        Button("Delete Route", role: .destructive) { engine.removeRoute(c.id); selection = RoutingSelection() }
    }

    /// The dot at the far end of the selected cable, to pick it up and put it somewhere else.
    private func endHandle(_ c: Connection, _ frames: [String: CGRect]) -> AnyView? {
        guard let (_, end) = point(c, frames) else { return nil }
        let at = movingCable == c.id ? dragPoint : end
        return AnyView(
            Circle().fill(MX.blue).frame(width: 14, height: 14)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .contentShape(Circle().inset(by: -8))
                .position(at)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
                    .onChanged { drag in movingCable = c.id; dragPoint = drag.location }
                    .onEnded { drag in finishCableMove(c, at: drag.location, frames: frames) })
                .help("Drag to an output or a bus to move this route there")
        )
    }

    private func receiver(at point: CGPoint, frames: [String: CGRect], excluding: String? = nil) -> String? {
        model.receivers.first { $0 != excluding && frames[$0]?.insetBy(dx: -8, dy: -6).contains(point) == true }
    }

    private func finishCableMove(_ c: Connection, at point: CGPoint, frames: [String: CGRect]) {
        defer { movingCable = nil }
        guard let target = receiver(at: point, frames: frames) else { return }
        if let problem = engine.moveRoute(c.id, to: target) { message = problem }
    }

    // MARK: Nodes

    private func node(_ endpoint: String, _ rect: CGRect, _ frames: [String: CGRect], width: CGFloat, dim: Bool = false) -> some View {
        let isBus = endpoint.hasPrefix("bus:")
        let isSender = model.senders.contains(endpoint)
        let isReceiver = model.receivers.contains(endpoint)
        let selected = selection.node == endpoint
        let connecting = dragFrom != nil || (movingNode != nil && model.senders.contains(movingNode ?? "")) || movingCable != nil
        let source = dragFrom ?? movingNode ?? movingCable.flatMap { id in engine.config.connections.first { $0.id == id }?.from }
        let dropping = connecting && isReceiver && source != endpoint
        let problem = source.flatMap { engine.connectionProblem(from: $0, to: endpoint, ignoring: movingCable) }
        return HStack(spacing: 8) {
            ChannelIcon(engine: engine, endpoint: endpoint, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(engine.routingName(endpoint, among: model.senders + model.outputs)).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(engine.name(of: endpoint))
                if connecting && isReceiver && source != endpoint, let problem {
                    Text(problem).font(.system(size: 10)).foregroundStyle(MX.record.opacity(0.9)).lineLimit(1)
                } else {
                    Text(kind(endpoint)).font(.system(size: 10)).foregroundStyle(endpoint == model.defaultOutput ? MX.blue : .secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: rect.width, height: rect.height)
        .background(selected ? MX.blue.opacity(0.14) : (isBus ? MX.purple.opacity(0.12) : MX.fillStrong), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(dropping ? (problem == nil ? MX.blue : MX.record.opacity(0.7)) : (selected ? MX.blue : (isBus ? MX.purple.opacity(0.5) : .clear)), lineWidth: dropping ? 2 : 1.5))
        .shadow(color: movingNode == endpoint ? .black.opacity(0.4) : .clear, radius: 10, y: 4)
        .opacity(dim ? 0.35 : ((connecting && isReceiver && source != endpoint && problem != nil) ? 0.55 : 1))
        .overlay(alignment: .leading) { if isReceiver { port().offset(x: -7) } }
        .overlay(alignment: .trailing) {
            if isSender {
                port(active: dragFrom == endpoint).offset(x: 7)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
                        .onChanged { drag in dragFrom = endpoint; dragPoint = drag.location }
                        .onEnded { drag in finishDrag(from: endpoint, at: drag.location, frames: frames) })
                    .help("Drag to an output or a bus to connect")
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { selection = RoutingSelection(cable: nil, node: endpoint) }
        // Carry the node: up and down to put it where you like, or onto an output to send it there.
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("canvas"))
            .onChanged { drag in
                movingNode = endpoint
                carry = CGSize(width: isSender ? drag.translation.width : 0, height: drag.translation.height)
                dragPoint = drag.location
            }
            .onEnded { drag in finishCarry(endpoint, rect: rect, drag: drag, frames: frames) })
        .contextMenu { nodeMenu(endpoint) }
        .position(x: rect.midX, y: rect.midY)
        .zIndex(movingNode == endpoint ? 5 : 0)
        .help(isSender ? "Drag me onto an output to send me there, or up and down to rearrange" : "Drag up or down to rearrange")
    }

    @ViewBuilder
    private func nodeMenu(_ endpoint: String) -> some View {
        Button("Show Inspector") { selection = RoutingSelection(cable: nil, node: endpoint) }
        if model.senders.contains(endpoint) && !engine.routes(from: endpoint).isEmpty {
            Menu("Send To") {
                ForEach(model.receivers.filter { $0 != endpoint }, id: \.self) { target in
                    Button(engine.name(of: target)) { if let p = engine.connectionProblem(from: endpoint, to: target) { message = p } else { engine.toggleRoute(from: endpoint, to: target) } }
                }
            }
        }
        if engine.routes(from: endpoint).count + engine.incoming(to: endpoint).count > 0 {
            Button("Disconnect All Routes") { engine.disconnectAll(endpoint); selection = RoutingSelection() }
        }
        if let id = Endpoint.value(endpoint, prefix: "bus:") {
            Divider()
            Button("Delete Bus", role: .destructive) { engine.removeBus(id); selection = RoutingSelection() }
        }
    }

    private func port(active: Bool = false) -> some View {
        Circle().fill(active ? MX.blue : Color(nsColor: .controlBackgroundColor)).frame(width: 14, height: 14)
            .overlay(Circle().stroke(active ? MX.blue : Color.secondary.opacity(0.8), lineWidth: 1.5))
            .contentShape(Circle().inset(by: -9))
    }

    private func kind(_ endpoint: String) -> String {
        if endpoint == model.defaultOutput { return "Default output" }
        if endpoint.hasPrefix("app:") { return "Application" }
        if endpoint.hasPrefix("clip:") { return "Sound" }
        if endpoint.hasPrefix("bus:") { let n = engine.incoming(to: endpoint).count; return "Mix bus · \(n) source\(n == 1 ? "" : "s")" }
        if let uid = Endpoint.value(endpoint, prefix: "in:") {
            let virtual = engine.device(uid: uid)?.transport == .virtual
            return virtual ? "Virtual microphone" : (engine.routes(from: endpoint).isEmpty ? "Input · not routed" : "Input")
        }
        if let uid = Endpoint.value(endpoint, prefix: "dev:") { return engine.device(uid: uid)?.transport == .virtual ? "Virtual speaker" : "Output" }
        return ""
    }

    private func finishDrag(from: String, at point: CGPoint, frames: [String: CGRect]) {
        defer { dragFrom = nil }
        guard let target = receiver(at: point, frames: frames) else { return }
        connect(from, target)
    }

    private func connect(_ from: String, _ target: String) {
        if let problem = engine.connectionProblem(from: from, to: target) { message = problem; return }
        if let existing = engine.cable(from: from, to: target) {
            if !existing.enabled { engine.toggleRoute(from: from, to: existing.to) }
            selection = RoutingSelection(cable: existing.id, node: nil)
        } else {
            engine.toggleRoute(from: from, to: target)
            selection = RoutingSelection(cable: engine.cable(from: from, to: target)?.id, node: nil)
        }
    }

    private func finishCarry(_ endpoint: String, rect: CGRect, drag: DragGesture.Value, frames: [String: CGRect]) {
        defer { movingNode = nil; carry = .zero }
        // Let go over an output or a bus: that is a route, and the node goes back where it was.
        let isSender = model.senders.contains(endpoint)
        if isSender, let target = receiver(at: drag.location, frames: frames.filter { $0.key != endpoint }, excluding: endpoint),
           abs(drag.translation.width) > nodeW * 0.6 {
            connect(endpoint, target)
            return
        }
        // Otherwise it stays where it was dropped, clear of its neighbours in the column.
        var saved = positions
        let column = [model.sources, model.buses, model.outputs].first { $0.contains(endpoint) } ?? []
        var y = max(Double(rect.minY + drag.translation.height), Double(top))
        let others = column.filter { $0 != endpoint }.compactMap { frames[$0] }
        var moved = true
        var guardCount = 0
        while moved && guardCount < 50 {
            moved = false; guardCount += 1
            for other in others where abs(Double(other.minY) - y) < Double(nodeH + 4) {
                y = Double(other.minY) + (y >= Double(other.minY) ? Double(nodeH + gap) : -Double(nodeH + gap))
                moved = true
            }
            y = max(y, Double(top))
        }
        saved[endpoint] = y
        savePositions(saved)
    }
}


/// A faint grid of dots, so the canvas reads as a space you can work in.
struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 24
            var path = Path()
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width { path.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)); x += step }
                y += step
            }
            context.fill(path, with: .color(.primary.opacity(0.12)))
        }
    }
}
