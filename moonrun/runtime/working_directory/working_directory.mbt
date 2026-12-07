///|
pub fn resolve_from(directory : String, path : String) -> String {
  // Leave empty names and symlink/.. resolution to the native filesystem.
  match (@sys.platform, path) {
    (_, "") => path
    (Windows, ['a'..<='z' | 'A'..<='Z', ':', ..])
    | (Windows, ['\\' | '/', '\\' | '/', ..])
    | (Linux | MacOS, ['/', ..]) => path
    (Windows, ['\\' | '/', ..]) => {
      let root = windows_root(directory)
      let prefix = if root.has_suffix("\\") || root.has_suffix("/") {
        root[:root.length() - 1]
      } else {
        root
      }
      prefix.to_owned() + path
    }
    _ => {
      let separator = if directory.has_suffix("/") ||
        (@sys.platform is Windows && directory.has_suffix("\\")) {
        ""
      } else {
        @path.sep.to_string()
      }
      directory + separator + path
    }
  }
}

///|
/// Preserve the spelling of drive, UNC, and device roots. The core Path API
/// does not expose the root component.
#warnings("-deprecated")
pub fn windows_root(path : String) -> StringView {
  @winpath.Path(path).root()
}
