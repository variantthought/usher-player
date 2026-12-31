/// How a video is fitted into its display area.
///
/// [fit] keeps the whole picture (black bars may remain), [zoom] enlarges a
/// little so only a small strip is cut off, and [fill] enlarges as much as
/// needed so nothing but the picture is shown (some of it may be cropped).
enum FitMode {
  /// Show the whole video, black bars possible (the default).
  fit,
  /// Enlarge a little, cropping a small strip at the edges.
  zoom,
  /// Enlarge as much as needed, cropping more at the edges.
  fill,
}
