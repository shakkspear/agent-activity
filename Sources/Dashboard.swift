import AppKit
import ImageIO
import SwiftUI

struct ChildRow: Identifiable, Equatable {
  let id, name, model, activity: String
  let status: JobStatus
  let warning: StallLevel
  let collapsed: Bool
  init(_ c: ChildLink, _ now: Double, _ options: DisplayOptions) {
    let j = c.job
    id = j.jobID
    name = j.nickname.isEmpty ? c.name : j.nickname + " · " + c.name
    model = j.model.isEmpty ? "" : modelDisplayName(j.model)
    activity =
      j.status == .running
      ? (j.flow.rows.last?.text ?? j.currentAction)
      : (j.status == .failed
        ? tr("job.error") : j.status == .quiet ? tr("job.quiet") : tr("job.done"))
    status = j.status
    warning = j.stallLevel(now: now, options: options)
    collapsed = j.status != .running && now - (c.finishedAt ?? now) > 4
  }
}
struct Card: Identifiable, Equatable {
  let id, source, effort, tier, model, account, title, action, elapsed, tokens: String
  let hasWave, running: Bool
  let picture: String
  let stamp: Double

  let flow: [FlowLine], children: [ChildRow], breakdown: String, childStall: Bool,
    childWarning: StallLevel, failed: Bool
  let warning: StallLevel
  init(_ j: JobLiveState, _ now: Double, _ options: DisplayOptions = .init()) {
    id = j.jobID
    source = j.source
    effort = j.effortName
    // A protocol writer's own label. Skip it when it only repeats the level.
    tier = j.tier.lowercased() == effort.lowercased() ? "" : j.tier.uppercased()
    model = j.modelName
    account = j.account
    title = j.briefTitle.isEmpty ? tr("task.untitled") : j.briefTitle
    let activeChild = j.descendants.map(\.job).filter { $0.status == .running }.max {
      $0.stallLevel(now: now, options: options).rawValue
        < $1.stallLevel(now: now, options: options).rawValue
    }
    hasWave = j.hasWave
    running = j.status == .running || activeChild != nil
    let image =
      ([j.preview] + j.descendants.map { $0.job.preview }).max { $0.modified < $1.modified }
      ?? j.preview
    picture = options.showThumbnails ? image.path : ""
    stamp = options.showThumbnails ? image.modified : 0
    failed = j.status == .failed
    let displayJob = j.status != .running && j.status != .failed ? activeChild ?? j : j
    warning = displayJob.stallLevel(now: now, options: options)
    switch displayJob.status {
    case .quiet: action = tr("job.quiet")
    case .done: action = tr("job.done")
    case .failed: action = j.failReason ?? tr("task.failed")
    case .running:
      action = displayJob.stallBadge(now: now, options: options) ?? displayJob.currentAction
    }
    elapsed = formatElapsed(j.elapsedSeconds(now: now, includingChildren: true))
    let nested = j.descendants
    children = nested.map { ChildRow($0, now, options) }
    childWarning =
      children.contains { $0.warning == .critical }
      ? .critical : children.contains { $0.warning == .warning } ? .warning : .normal
    childStall = childWarning != .normal
    let childCounts = nested.compactMap { $0.job.reportedTokens }
    let sum = childCounts.reduce(0) { min(Int.max / 1024, $0 + $1) }
    let own = j.reportedTokens
    let partial =
      childCounts.count < nested.count || own == nil || j.partial
      || nested.contains { $0.job.partial }
    tokens = tokenDisplay(own != nil || !childCounts.isEmpty ? (own ?? 0) + sum : nil)
    breakdown =
      tr(
        "sub.total", tokenDisplay(own),
        tokenDisplay(nested.isEmpty ? 0 : childCounts.isEmpty ? nil : sum))
      + (partial ? " · " + tr("flow.missing") : "")
    flow = j.flow.rows.reversed()
  }
}

final class Board: ObservableObject {
  @Published var options = DisplayOptions()
  @Published var settingsRevision = 0
  @Published var page = 0
  @Published var cards: [Card] = [] {
    didSet { if cards.isEmpty && page != 0 { page = 0 } }
  }
  @Published var status = tr("board.wait")
  var close: () -> Void = {}

}

func localPreview(_ path: String, stamp: Double, size: Int) -> NSImage? {
  struct Cache { static let images = NSCache<NSString, NSImage>() }
  Cache.images.countLimit = 18
  let key = "\(path)|\(stamp)|\(size)" as NSString
  if let existing = Cache.images.object(forKey: key) { return existing }
  let url = URL(fileURLWithPath: path)
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
    let cg = CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
      ] as CFDictionary)
  else { return nil }
  let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
  Cache.images.setObject(img, forKey: key)
  return img
}

private let ink = Color(.sRGB, red: 238 / 255, green: 241 / 255, blue: 246 / 255, opacity: 1)
private let amber = Color(.sRGB, red: 242 / 255, green: 200 / 255, blue: 121 / 255, opacity: 1)
private let violet = Color(red: 0.79, green: 0.64, blue: 1)
private let mint = Color(red: 0.48, green: 0.79, blue: 0.68)

struct BoardView: View {
  @ObservedObject var board: Board
  @Environment(\.sizeCategory) private var textSize
  var body: some View {
    GeometryReader { geo in
      let column: CGFloat = textSize.isAccessibilityCategory ? 380 : 300
      let count = max(1, min(3, Int(geo.size.width / column)))
      let pages = max(1, (board.cards.count + count - 1) / count)
      let index = min(board.page, pages - 1)
      let first = index * count
      let narrow = geo.size.width < 400
      let title = Text(tr("app.title")).font(
        .system(size: geo.size.width < 420 ? 20 : 23, weight: .semibold)
      ).lineLimit(1).fixedSize()
      let status = Text(board.status).font(.system(size: narrow ? 12 : 13)).foregroundColor(amber)
        .help(board.status)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: narrow ? 6 : 10) {
          if narrow {
            VStack(alignment: .leading, spacing: 1) {
              title
              status.lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
          } else {
            title
            status.lineLimit(1)
            Spacer(minLength: 2)
          }
          if pages > 1 {
            Button {
              board.page = max(0, index - 1)
            } label: {
              Image(systemName: "chevron.left")
            }.disabled(index == 0).accessibilityLabel(tr("flow.prev"))
            Text("\(index+1)/\(pages)").font(.system(size: 11)).monospacedDigit()
            Button {
              board.page = min(pages - 1, index + 1)
            } label: {
              Image(systemName: "chevron.right")
            }.disabled(index == pages - 1).accessibilityLabel(tr("flow.more"))
          }
          Button(action: board.close) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).frame(
              width: 24, height: 24)
          }.accessibilityLabel(tr("board.close"))
        }.buttonStyle(.plain).padding(.leading, 20).padding(.trailing, 50).frame(
          height: narrow ? 56 : geo.size.height < 325 ? 44 : 55)
        if board.cards.isEmpty {
          Label(tr("board.waitDetail"), systemImage: "clock").font(.system(size: 14))
            .foregroundColor(amber).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          HStack(alignment: .top, spacing: 24) {
            ForEach(board.cards[first..<min(board.cards.count, first + count)]) { card in
              ActivityCard(card: card, options: board.options)
            }
          }.padding(.horizontal, 20).padding(.bottom, 13)
        }
      }.background(
        RoundedRectangle(cornerRadius: 26).fill(.black.opacity(Double(board.options.shade) / 100))
      ).foregroundColor(ink).shadow(color: .black.opacity(0.6), radius: 2.5, x: 0, y: 1)
        .onChange(of: pages) { _, total in
          if board.page >= total { board.page = total - 1 }
        }
    }
  }
}

private struct ActivityCard: View {
  @Environment(\.colorSchemeContrast) private var contrast
  @ScaledMetric(relativeTo: .body) private var scaledBodySize: CGFloat = 13
  private var bodySize: CGFloat {
    max(
      scaledBodySize, NSFont.preferredFont(forTextStyle: .body, options: [:]).pointSize,
      CommandLine.arguments.contains("--qa-large-text") ? 18 : 13) + CGFloat(options.typeSize - 13)
  }
  private var highContrast: Bool {
    contrast == .increased || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
      || CommandLine.arguments.contains("--qa-contrast")
  }
  private var reduceAnimations: Bool {
    reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      || CommandLine.arguments.contains("--qa-reduce-motion")
  }

  let card: Card
  let options: DisplayOptions
  @State private var expandFinished = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  static let clock: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()
  var body: some View {
    GeometryReader { geo in
      let compact = geo.size.height < 255
      let width = min(
        geo.size.width * 0.62,
        min(200, max(72, geo.size.width * 0.30)) * CGFloat(options.thumbnail) / 100)
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(card.source).font(.system(size: 16, weight: .semibold))
          Circle().fill(
            card.source == "Codex"
              ? mint
              : card.source == "Claude" ? Color.orange : Color(red: 0.69, green: 0.65, blue: 0.87)
          ).frame(width: 6, height: 6)
            .alignmentGuide(.firstTextBaseline) { $0.height + 2 }
          if !card.effort.isEmpty {
            Text(card.effort)
              .font(.system(size: 13, weight: card.hasWave ? .semibold : .regular))
              .foregroundColor(card.hasWave ? violet : amber)
          }
          if !card.tier.isEmpty {
            Text(card.tier).font(.system(size: 12)).foregroundColor(amber)
          }
          if card.hasWave && options.waves && !reduceAnimations {
            UltraWave(moving: card.running).frame(
              width: min(108, max(48, geo.size.width - 192)), height: 11
            )
            .alignmentGuide(.firstTextBaseline) { $0.height - 1 }
          }
          Spacer(minLength: 2)
          Text(card.elapsed).font(.system(size: 12)).monospacedDigit().foregroundColor(amber)
        }.lineLimit(1)
        Text(card.model + (card.account.isEmpty ? "" : "  @" + card.account)).font(
          .system(size: 12)
        ).foregroundColor(amber).lineLimit(1).padding(.top, 3)
        Text(card.title).font(
          .system(size: (compact ? 16 : 19) + max(0, bodySize - 13), weight: .semibold)
        ).lineLimit(1).help(card.title).padding(.top, 3)
        if !card.children.isEmpty {
          let running = card.children.filter { $0.status == .running }.count
          HStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
            Text(tr("sub.count", card.children.count, running))
            if card.childStall {
              Label(tr("sub.stalled"), systemImage: "exclamationmark.triangle.fill")
                .foregroundColor(card.childWarning == .critical ? .red : .orange).lineLimit(1).help(
                  tr("sub.stalled"))
            }
            Spacer()
            if card.children.contains(where: { $0.collapsed }) {
              Button {
                expandFinished.toggle()
              } label: {
                Image(systemName: expandFinished ? "chevron.up" : "chevron.down")
              }
              .buttonStyle(.plain).accessibilityLabel(
                tr("sub.finished", card.children.filter { $0.collapsed }.count))
            }
          }.font(.system(size: 11, weight: .medium)).foregroundColor(amber).padding(.top, 5)
        }
        if card.warning != .normal || card.failed {
          Label(card.action, systemImage: "exclamationmark.triangle.fill").font(
            .system(size: 12, weight: .semibold)
          )
          .foregroundColor(
            card.failed || card.warning == .critical
              ? Color(red: 1, green: 0.65, blue: 0.60) : Color(red: 1, green: 0.81, blue: 0.48)
          )
          .lineLimit(1).padding(.horizontal, 7).padding(.vertical, 2)
          .background(.black.opacity(highContrast ? 0.85 : 0.58), in: Capsule())
        }
        ScrollView(.vertical, showsIndicators: true) {
          VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            ForEach(card.children.filter { !$0.collapsed || expandFinished }) { c in child(c) }
            if card.flow.isEmpty && !card.failed && card.warning == .normal {
              Text(card.action).font(.system(size: 15, weight: .semibold)).lineLimit(2)
            }
            ForEach(Array(card.flow.prefix(options.rows).enumerated()), id: \.element.id) {
              i, row in
              line(row, i)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7)
        }
        .accessibilityLabel(tr("flow.history"))
        .mask(
          GeometryReader { g in
            let stop = min(0.15, 6 / max(1, g.size.height))
            LinearGradient(
              stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: stop),
                .init(color: .black, location: 1 - stop), .init(color: .clear, location: 1),
              ], startPoint: .top, endPoint: .bottom)
          }
        ).padding(.top, compact ? 3 : 7)
        HStack(alignment: .bottom, spacing: 8) {
          Text(card.tokens).font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundColor(amber).help(card.breakdown).accessibilityHint(card.breakdown)
          Spacer()
          if options.showThumbnails, !card.picture.isEmpty,
            let im = localPreview(card.picture, stamp: card.stamp, size: 400)
          {
            let room = min(
              width * 0.85, max(0, geo.size.height - (card.children.isEmpty ? 156 : 184)),
              geo.size.height * 0.40)
            let scale = min(width / im.size.width, room / im.size.height)
            if im.size.width * scale >= 71.5 {
              Image(nsImage: im).resizable().frame(
                width: im.size.width * scale, height: im.size.height * scale
              )
              .clipShape(RoundedRectangle(cornerRadius: 6))
              .overlay(
                RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.25), lineWidth: 0.6)
              )
              .shadow(color: .black.opacity(0.38), radius: 2, y: 1).allowsHitTesting(false)
              .accessibilityLabel(tr("preview.alt"))
            }
          }
        }.padding(.top, 6).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
  private func child(_ c: ChildRow) -> some View {
    HStack(spacing: 5) {
      Circle().fill(
        c.status == .failed || c.warning == .critical
          ? Color.red : c.warning == .warning ? .orange : c.status == .running ? mint : .gray
      ).frame(width: 6, height: 6)
      Text(c.name).fontWeight(.semibold)
      if !c.model.isEmpty { Text(c.model).foregroundColor(amber) }
      Text(c.activity).foregroundColor(ink.opacity(0.75))
    }.font(.system(size: 11)).lineLimit(1).opacity(c.status == .running ? 1 : 0.65)
      .help([c.name, c.model, c.activity].joined(separator: " · "))
  }
  private func flowText(_ row: FlowLine, current: Bool) -> Text {
    let normal = Font.system(size: current ? bodySize + 2 : bodySize)
    let separator = Text("\u{2009}·\u{2009}").font(normal).fontWeight(.regular)
    var label = Text(row.verb).font(normal).fontWeight(current ? .semibold : .medium)
    if !row.object.isEmpty {
      let detail = Text(verbatim: row.object).font(
        .system(size: bodySize - 0.5, design: .monospaced))
      label = Text("\(label)\(separator)\(detail)")
    }
    for metric in row.metrics.components(separatedBy: " · ") where !metric.isEmpty {
      let detail = Text(verbatim: metric).font(normal)
      label = Text("\(label)\(separator)\(detail)")
    }
    if let sec = row.seconds {
      let detail = Text(verbatim: durationLabel(sec)).font(normal)
      label = Text("\(label)\(separator)\(detail)")
    }
    return label
  }
  private func line(_ row: FlowLine, _ i: Int) -> some View {
    let current = i == 0
    let color =
      row.failed
      ? Color(red: 1, green: 0.51, blue: 0.48)
      : current
        ? ink
        : amber.opacity(
          (highContrast ? 0.98 : 0.89) - (highContrast ? 0.13 : 0.27) * Double(min(11, i)) / 11)
    return HStack(alignment: .firstTextBaseline, spacing: 5) {
      if current && card.running && !row.done {
        Group {
          if reduceAnimations {
            Circle().fill(mint).frame(width: 5, height: 5)
          } else {
            ActivityDot().frame(width: 7, height: 7)
          }
        }.alignmentGuide(.firstTextBaseline) { d in
          d.height / 2 + NSFont.systemFont(ofSize: bodySize + 2, weight: .semibold).capHeight / 2
        }
      }
      flowText(row, current: current)
        .foregroundColor(color).lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading).help(row.text)
      if let date = row.time {
        Text(Self.clock.string(from: Date(timeIntervalSince1970: date)))
          .font(.system(size: 10)).monospacedDigit().foregroundColor(
            ink.opacity(highContrast ? 0.94 : 0.70)
          ).fixedSize()
      }
    }
  }
}

/// Core Animation pulses one composited dot without refreshing the action list.
private struct ActivityDot: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView {
    let v = NSView()
    v.wantsLayer = true
    v.layer?.backgroundColor = NSColor(srgbRed: 0.48, green: 0.79, blue: 0.68, alpha: 1).cgColor
    v.layer?.cornerRadius = 3.5
    let pulse = CABasicAnimation(keyPath: "opacity")
    pulse.fromValue = 0.36
    pulse.toValue = 0.95
    pulse.duration = 1.4
    pulse.autoreverses = true
    pulse.repeatCount = .infinity
    v.layer?.add(pulse, forKey: "pulse")
    return v
  }
  func updateNSView(_ view: NSView, context: Context) {}
}
