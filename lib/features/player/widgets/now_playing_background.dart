import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../shared/widgets/artwork_image.dart';

/// The full-bleed backdrop behind the now-playing content.
///
/// When artwork is available it shows a heavily blurred, dimmed copy of it so
/// the screen feels like it belongs to the song; otherwise it is the plain page
/// colour. A scrim in that same colour is layered on top so the title, slider,
/// and controls stay legible. Artwork that fails to load quietly leaves the
/// plain page - the background is decorative and never blocks playback.
class NowPlayingBackground extends StatelessWidget {
  const NowPlayingBackground({required this.artworkUri, super.key});

  /// Device pixels the blurred backdrop is decoded across.
  static const int _backdropDecodeExtent = 256;

  final Uri? artworkUri;

  @override
  Widget build(BuildContext context) {
    final Color page = Theme.of(context).scaffoldBackgroundColor;
    final Uri? uri = artworkUri;
    // The backdrop is expensive to paint (a full-screen 40px gaussian blur) but
    // changes only when the track's artwork changes. A RepaintBoundary gives it
    // its own retained compositing layer so the high-frequency playback updates
    // layered above it - the ~4 Hz progress bar, the equalizer indicator - never
    // re-rasterize the blur. That isolation matters more on 90/120/144 Hz panels,
    // where there are simply more frames in which the cached layer pays off.
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: page),
          if (uri != null) ...[
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
              child: Image(
                // Decoded far smaller than the screen on purpose. A 40px
                // gaussian blur destroys every detail a larger decode would
                // buy, so a full-screen 4K backdrop would cost tens of
                // megabytes to look identical. This is the one artwork
                // surface whose bound is a constant rather than its box.
                image: artworkImageProvider(
                  uri,
                  decodeExtent: _backdropDecodeExtent,
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                // A failed/decoding image leaves just the page showing.
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                frameBuilder: (context, child, frame, wasSync) {
                  if (wasSync || frame != null) return child;
                  return const SizedBox.shrink();
                },
              ),
            ),
            // Scrim: settle toward the bottom where the controls live.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    page.withValues(alpha: 0.30),
                    page.withValues(alpha: 0.70),
                    page.withValues(alpha: 0.92),
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
