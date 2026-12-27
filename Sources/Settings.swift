import AppKit
import SwiftUI

enum Dial: String, CaseIterable {
  case shade, typeSize, thumbnail, rows, yellow, red, linger
  var range: ClosedRange<Int> {
    switch self {
    case .shade: return 0...65
    case .typeSize: return 12...20
    case .thumbnail: return 75...150
    case .rows: return 1...12
    case .yellow: return 1...12
    case .red: return 2...14
    case .linger: return 1...30
    }
  }
  var initial: Int {
    switch self {
    case .shade: return 0
    case .typeSize: return 13
    case .thumbnail: return 100
    case .rows: return 12
    case .yellow: return 3
    case .red: return 8
    case .linger: return 5
    }
  }
  func read(_ d: UserDefaults) -> Int {
    let n = (d.object(forKey: rawValue) as? Int) ?? initial
    return min(range.upperBound, max(range.lowerBound, n))
  }
}
struct DisplayOptions: Equatable {
  var shade = 0, typeSize = 13, thumbnail = 100, rows = 12, yellow = 3, red = 8, linger = 5
  var showThumbnails = false
  var waves = true
  init() {}
  init(_ d: UserDefaults) {
    shade = Dial.shade.read(d)
    typeSize = Dial.typeSize.read(d)
    rows = Dial.rows.read(d)
    showThumbnails = d.bool(forKey: "showThumbnails")
    thumbnail = Dial.thumbnail.read(d)
    yellow = Dial.yellow.read(d)
    red = max(yellow + 1, Dial.red.read(d))
    linger = Dial.linger.read(d)
    waves = !d.bool(forKey: "wavesOff")
  }
}

private final class SettingsWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  var dismiss: (() -> Void)?
  override func cancelOperation(_ sender: Any?) { dismiss?() }
}

final class SettingsPanel {
  private let window: SettingsWindow
  private var clickOutside: Any?
  init(delegate: AppDelegate) {
    let root = SettingsView(board: delegate.board, app: delegate)
    let host = NSHostingView(rootView: root)
    window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: NSSize(width: 362, height: 470)),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.title = tr("set.title")
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    window.hidesOnDeactivate = false
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.becomesKeyOnlyIfNeeded = true
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
    window.level = .popUpMenu
    window.contentView = host
    window.dismiss = { [weak self] in self?.close() }
  }
  /// In another app's full-screen space this window opens out of sight on the desktops. Close it
  /// so it is not waiting there later. The space is only known shortly after ordering in.
  func closeIfUnseen(_ then: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      guard let self, self.window.isVisible, !self.window.isOnActiveSpace else { return }
      self.close()
      then()
    }
  }
  func localize() { window.title = tr("set.title") }
  func containsScreenPoint(_ point: NSPoint) -> Bool { window.frame.contains(point) }
  func toggle(at button: NSStatusBarButton, keyboard: Bool, unseen: @escaping () -> Void = {}) {
    if window.isVisible {
      close()
      return
    }
    guard let anchor = button.window, let screen = anchor.screen else { return }
    let rect = anchor.convertToScreen(button.convert(button.bounds, to: nil))
    let safe = screen.visibleFrame
    let x = min(
      max(safe.minX + 8, rect.midX - window.frame.width + 30), safe.maxX - window.frame.width - 8)
    window.setFrameTopLeftPoint(NSPoint(x: x, y: min(rect.minY, safe.maxY) - 5))
    window.title = tr("set.title")
    if keyboard { window.makeKeyAndOrderFront(nil) } else { window.orderFrontRegardless() }
    closeIfUnseen(unseen)
    if clickOutside == nil {
      clickOutside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])
      {
        [weak self] _ in
        guard let self, !self.window.frame.contains(NSEvent.mouseLocation) else { return }
        self.close()
      }
    }
  }
  func close() {
    window.orderOut(nil)
    if let clickOutside {
      NSEvent.removeMonitor(clickOutside)
      self.clickOutside = nil
    }
  }
  deinit { if let clickOutside { NSEvent.removeMonitor(clickOutside) } }
}

private struct SettingsView: View {
  @ObservedObject var board: Board
  unowned let app: AppDelegate
  @State private var tab = 0
  @Environment(\.accessibilityReduceTransparency) var opaque
  @Environment(\.colorSchemeContrast) var contrast
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  private var increasedContrast: Bool {
    contrast == .increased || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
      || CommandLine.arguments.contains("--qa-contrast")
  }
  private var solidBackground: Bool {
    opaque || increasedContrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
      || CommandLine.arguments.contains("--qa-opaque")
  }

  private let amber = Color(red: 0.96, green: 0.80, blue: 0.52)
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack(spacing: 9) {
        Image(systemName: "waveform.path.ecg").foregroundStyle(amber).accessibilityHidden(true)
        Text("Agent Activity").font(.system(size: 20, weight: .semibold))
        Spacer()
        Button {
          app.settingsPanel?.close()
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain).accessibilityLabel(tr("set.close")).keyboardShortcut(.cancelAction)
      }
      Picker(tr("set.title"), selection: $tab) {
        ForEach(Array(["appearance", "behavior", "sources"].enumerated()), id: \.offset) { i, key in
          Text(tr("set." + key)).tag(i)
        }
      }.pickerStyle(.segmented).labelsHidden().accessibilityLabel(tr("set.title"))
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if tab == 0 {
            dial(.shade, "%")
            dial(.typeSize, " pt")
            toggle("menu.thumbnails", board.options.showThumbnails, app.toggleThumbnails)
            if board.options.showThumbnails { dial(.thumbnail, "%") }
            dial(.rows, "")
            toggle("set.waves", board.options.waves) { app.updateFlag("wavesOff") }
            HStack {
              Text(tr("set.language"))
              Spacer()
              Picker(
                "",
                selection: Binding(
                  get: {
                    app.defaults.string(forKey: "displayLanguage") ?? "system"
                  }, set: app.setLanguage)
              ) {
                Text(tr("set.system")).tag("system")
                Text("中文").tag("zh-Hans")
                Text("English").tag("en")
              }.pickerStyle(.menu).labelsHidden().accessibilityLabel(tr("set.language"))
            }
          } else if tab == 1 {
            dial(.yellow, " " + tr("set.min"))
            dial(.red, " " + tr("set.min"))
            dial(.linger, " " + tr("set.sec"))
            toggle("menu.auto", app.autoOpen, app.toggleAutoOpen)
            toggle("menu.pin", app.pinned, app.togglePin)
            toggle("set.lock", app.locked, app.toggleLock)
            Text(app.shortcutAvailable ? tr("set.chord") : tr("menu.shortcutBusy"))
              .font(.caption).foregroundStyle(amber)
          } else {
            ForEach(Provider.allCases, id: \.rawValue) { p in
              switchRow(p == .live ? tr("menu.protocol") : p.rawValue, app.providers.contains(p)) {
                app.toggleProvider(p)
              }
            }
            Divider()
            toggle("menu.quiet", !app.defaults.bool(forKey: "showChat"), app.quiet)
            if board.options.showThumbnails {
              toggle("menu.images", app.defaults.bool(forKey: "externalImages"), app.images)
            }
            toggle("menu.login", app.loginEnabled, app.login)
          }
        }.padding(.horizontal, 3).padding(.vertical, 4)
      }
      Divider()
      HStack {
        Button(tr("set.preview"), action: app.preview).buttonStyle(.borderedProminent).tint(.teal)
        Spacer()
        Button(tr("set.reset"), action: app.resetSettings)
        Menu {
          Button(tr("menu.show"), action: app.show)
          Button(tr("menu.hide"), action: app.hide)
          Button(tr("menu.about"), action: app.about)
          Button(tr("menu.quit"), action: app.quit)
        } label: {
          Image(systemName: "ellipsis")
        }.fixedSize().accessibilityLabel(tr("set.more"))
      }.controlSize(.small)
    }.toggleStyle(.switch).controlSize(.small).font(.system(size: 13))
      .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
      .background {
        if solidBackground {
          RoundedRectangle(cornerRadius: 22).fill(Color(white: 0.14))
        } else {
          Color.black.opacity(0.12).glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 22))
      .overlay(
        RoundedRectangle(cornerRadius: 22).strokeBorder(
          .white.opacity(increasedContrast ? 0.75 : 0.19))
      )
      .environment(\.colorScheme, .dark)
      .environment(\.locale, Locale(identifier: UIStrings.language))
      .transaction { transaction in
        if reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
          || CommandLine.arguments.contains("--qa-reduce-motion")
        {
          transaction.disablesAnimations = true
          transaction.animation = nil
        }
      }
  }
  private func toggle(_ key: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
    switchRow(tr(key), on, action)
  }
  private func switchRow(_ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
    HStack {
      Text(label)
      Spacer()
      Toggle("", isOn: Binding(get: { on }, set: { _ in action() }))
        .labelsHidden().accessibilityLabel(label)
    }
  }
  private func dial(_ d: Dial, _ unit: String) -> some View {
    let label = tr("set." + d.rawValue)
    let v = d.read(app.defaults)
    return VStack(spacing: 3) {
      HStack {
        Text(label)
        Spacer()
        Text(String(v) + unit).monospacedDigit().foregroundStyle(amber)
      }
      Slider(
        value: Binding(
          get: { Double(d.read(app.defaults)) }, set: { app.setDial(d, Int($0.rounded())) }),
        in: Double(d.range.lowerBound)...Double(d.range.upperBound), step: 1
      ) { EmptyView() }
      .labelsHidden().accessibilityLabel(label).accessibilityValue(String(v) + unit)
    }
  }
}
