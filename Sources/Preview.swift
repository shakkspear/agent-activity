import Foundation

extension JobLiveState {
  /// Accept local image artifacts explicitly named by a screenshot or image tool.
  func recordImage(tool: String, args: Object) {
    let base = cwd
    let name = tool.lowercased()
    var path: String?
    if name.contains("screenshot") || ["view_image", "open_image", "image_view"].contains(name) {
      for key in ["path", "file_path", "output", "filename", "OutputPath", "screenshot_path"] {
        if let value = args[key] as? String {
          path = value
          break
        }
      }
    } else if ["bash", "run_command", "exec_command", "run_shell_command"].contains(name) {
      let command = (args["command"] ?? args["cmd"] ?? args["CommandLine"]) as? String ?? ""
      // Keep quoted arguments intact. For bare paths stop at the first image suffix
      // and never consume another option or cross a shell command boundary.
      let pattern = #"(?i)--screenshot(?:=|[ \t]+)("[^"\r\n]+\.(?:png|jpe?g|webp)"|'[^'\r\n]+\.(?:png|jpe?g|webp)'|(?:(?![ \t]+-)[^"'\r\n;&|<>])+?\.(?:png|jpe?g|webp)(?=$|[\s;&|<>]))"#
      if let arg = matches(pattern, command, group: 1).first {
        if arg.first == "\"" || arg.first == "'" {
          path = String(arg.dropFirst().dropLast())
        } else {
          path = arg.replacingOccurrences(of: #"\ "#, with: " ")
        }
      }
    }
    guard let raw = path, !raw.contains("://"), raw.hasPrefix("/") || !base.isEmpty else {
      return
    }
    imageRequest =
      raw.hasPrefix("/")
      ? URL(fileURLWithPath: raw, isDirectory: false)
      : URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent(
        raw, isDirectory: false)
  }
  // Test the lexical path before any filesystem access that could request a privacy permission.
  static func inPreviewScope(_ url: URL, roots: [URL]) -> Bool {
    guard !url.pathComponents.contains(".."),
      let root = roots.first(where: { url.path.hasPrefix($0.path + "/") })
    else { return false }
    return url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
  }
  func acceptImage(_ url: URL) {
    guard ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()),
      let v = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
      ]),
      v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize, size > 0,
      size < 40_000_000,
      let t = v.contentModificationDate?.timeIntervalSince1970, t >= preview.modified
    else { return }
    preview = (url.path, t)
  }
}
