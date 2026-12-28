/// How much data a streamed song may take, in the order of the Rust core's
/// `StreamQualityChoice`. Downloads are not concerned: they are always the
/// original file.
enum StreamingQuality {
  /// As much as the connection carries without stopping.
  automatic,

  /// At most 64 kbps.
  dataSaver,

  /// At most 128 kbps.
  standard,

  /// At most 256 kbps.
  high,

  /// The file as it is on the server.
  original;

  /// The choice stored as [name], or null for anything else.
  static StreamingQuality? fromName(Object? name) {
    for (final StreamingQuality quality in values) {
      if (quality.name == name) return quality;
    }
    return null;
  }
}
