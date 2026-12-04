import 'package:flutter/material.dart';

import '../../zh_script.dart';
import '../widgets/glass.dart';
import 'fade_presence.dart';

class PlayerRouteNoticeBadge extends StatelessWidget {
  const PlayerRouteNoticeBadge({
    super.key,
    required this.text,
    this.bottom = 0,
  });

  final String? text;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final message = (text ?? '').trim();
    return Positioned(
      left: 0,
      right: 0,
      bottom: bottom,
      child: IgnorePointer(
        child: FadePresence(
          child: message.isEmpty
              ? null
              : Center(
                  child: GlassSurface(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 18,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 15,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            zh(message),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
