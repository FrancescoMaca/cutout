//
//  PinnedSpace.swift
//  Cutout
//

import AppKit

/// Keeps a window still while macOS slides from one desktop to another.
///
/// `.canJoinAllSpaces` and `.stationary` aren't enough: during a swipe the window still belongs to
/// the desktop it was on and travels with it. This creates a separate space above the desktops and
/// leaves the window only there, so the swipe has nothing to move.
///
/// There is no public API for this. The functions come from the private SkyLight framework and are
/// looked up while the app runs. If a macOS update removes one, `init` returns nil and the window
/// behaves like a regular all-desktops window.
final class PinnedSpace {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, UInt64, Int32) -> Void
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Void
    private typealias ChangeWindowSpaces = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias MoveWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void

    /// Above the desktops (0) and below the system's password and lock screen layers (200 and up),
    /// so the island and what it shows stay off a locked Mac.
    private static let restingLevel: Int32 = 1
    /// Above the lock screen. Only for the moment the emptied island takes to shrink into the notch.
    private static let lockScreenLevel: Int32 = 400
    /// The current, other and user desktops: everything the window has to leave.
    private static let desktops: Int32 = 0x7

    private let connection: Int32
    private let restingSpace: UInt64
    private let lockScreenSpace: UInt64
    private let addWindows: ChangeWindowSpaces
    private let removeWindows: ChangeWindowSpaces
    private let moveWindows: MoveWindows

    init?() {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
            return nil
        }

        func load<Function>(_ name: String, as type: Function.Type) -> Function? {
            dlsym(skyLight, name).map { unsafeBitCast($0, to: type) }
        }

        guard
            let mainConnectionID = load("SLSMainConnectionID", as: MainConnectionID.self),
            let createSpace = load("SLSSpaceCreate", as: SpaceCreate.self),
            let setLevel = load("SLSSpaceSetAbsoluteLevel", as: SpaceSetAbsoluteLevel.self),
            let showSpaces = load("SLSShowSpaces", as: ShowSpaces.self),
            let addWindows = load("SLSAddWindowsToSpaces", as: ChangeWindowSpaces.self),
            let removeWindows = load("SLSRemoveWindowsFromSpaces", as: ChangeWindowSpaces.self),
            let moveWindows = load("SLSSpaceAddWindowsAndRemoveFromSpaces", as: MoveWindows.self)
        else { return nil }

        let connection = mainConnectionID()
        func makeSpace(level: Int32) -> UInt64? {
            // The flag has to be 1, or Finder draws desktop icons into the new space.
            let space = createSpace(connection, 1, nil)
            guard space != 0 else { return nil }
            setLevel(connection, space, level)
            showSpaces(connection, [NSNumber(value: space)] as CFArray)
            return space
        }

        guard
            let restingSpace = makeSpace(level: Self.restingLevel),
            let lockScreenSpace = makeSpace(level: Self.lockScreenLevel)
        else { return nil }

        self.connection = connection
        self.restingSpace = restingSpace
        self.lockScreenSpace = lockScreenSpace
        self.addWindows = addWindows
        self.removeWindows = removeWindows
        self.moveWindows = moveWindows
    }

    /// Safe to call again. Ordering a window to the front can put it back on a desktop.
    func pin(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        let windows = list(window.windowNumber)
        // Join the new space first, so the window is never without one.
        addWindows(connection, windows, list(restingSpace))
        moveWindows(connection, restingSpace, windows, Self.desktops)
        removeWindows(connection, windows, list(lockScreenSpace))
    }

    /// The caller must `pin` the window again as soon as its animation is over.
    func raiseAboveLockScreen(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        let windows = list(window.windowNumber)
        addWindows(connection, windows, list(lockScreenSpace))
        removeWindows(connection, windows, list(restingSpace))
    }

    /// Hands the window back to the normal desktops.
    func unpin(_ window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        let windows = list(window.windowNumber)
        removeWindows(connection, windows, list(restingSpace))
        removeWindows(connection, windows, list(lockScreenSpace))
        window.orderOut(nil)
        window.orderFrontRegardless()
    }

    private func list<Number: BinaryInteger>(_ number: Number) -> CFArray {
        [NSNumber(value: UInt64(number))] as CFArray
    }
}
