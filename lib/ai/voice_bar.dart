import 'package:material_ui/material_ui.dart';

import '../ui/glass/glass_look.dart';
import '../ui/message.dart';
import '../ui/orb.dart';
import 'chat_panel.dart' show ChatDesk, SendButton;
import 'voice_chat.dart';

OrbMood _mood(VoiceStep? step) => switch (step) {
  null || VoiceStep.begins || VoiceStep.needsTap => OrbMood.waits,
  VoiceStep.listens || VoiceStep.hears => OrbMood.listens,
  VoiceStep.sends || VoiceStep.thinks => OrbMood.thinks,
  VoiceStep.speaks => OrbMood.speaks,
};

/// In the place of the question, while the user talks with the AI.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.voice, required this.onSmall});
  final VoiceChat voice;

  /// Closes the chat; the talk goes on.
  final VoidCallback onSmall;

  @override
  Widget build(BuildContext context) {
    final step = voice.step, theme = Theme.of(context), look = GlassLook.of(context).chatLook;
    final retry = step == VoiceStep.needsTap;
    final busy = step == VoiceStep.thinks || step == VoiceStep.speaks;
    final says = switch (step) {
      null || VoiceStep.begins => switch (voice.part) {
        null || 1 => 'Getting ready …',
        final p => 'Getting ready, only this first time: ${(p * 100).floor()} %',
      },
      VoiceStep.listens || VoiceStep.hears => 'Listening …',
      VoiceStep.needsTap => 'Tap the circle to go on',
      VoiceStep.sends => 'Thinking …',
      VoiceStep.thinks => 'Thinking …  Tap the circle to stop.',
      VoiceStep.speaks => 'Tap the circle to interrupt.',
    };
    Widget button(IconData icon, String hint, VoidCallback onPressed) => IconButton(
      tooltip: hint,
      onPressed: onPressed,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(46),
        backgroundColor: look.well,
        foregroundColor: look.ink,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              button(Icons.close_fullscreen, 'Make the chat small', onSmall),
              Semantics(
                button: busy || retry,
                label: retry
                    ? 'Go on'
                    : busy
                    ? 'Interrupt'
                    : null,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: retry ? voice.goOn : voice.interrupt,
                  child: SizedBox.square(
                    dimension: 116,
                    child: Orb(mood: _mood(step), level: voice.level),
                  ),
                ),
              ),
              button(Icons.close, 'End the talk', voice.end),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              const SizedBox(width: 46),
              Expanded(
                child: Text(
                  says,
                  style: theme.textTheme.bodyMedium?.copyWith(color: look.soft),
                  textAlign: TextAlign.center,
                ),
              ),
              SizedBox(
                width: 46,
                height: 40,
                child: Center(
                  child: step == VoiceStep.listens || step == VoiceStep.hears
                      ? SendButton(
                          'Send what I said',
                          Icons.arrow_upward_rounded,
                          step == VoiceStep.hears ? voice.send : null,
                        )
                      : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The round blob in the place of a chat that was made small while the user talks with the AI. Fills the room that it can be moved in, and
/// says why a talk has ended.
class VoiceBlob extends StatefulWidget {
  const VoiceBlob({
    super.key,
    required this.voice,
    required this.desk,
    required this.small,
    required this.onOpen,
    this.above = 0,
  });
  final VoiceChat voice;

  /// The chat that it is for; null if there is none to open.
  final ChatDesk? desk;

  /// What is free below it.
  final double above;

  /// The chat is not on the screen.
  final bool small;
  final VoidCallback onOpen;

  static const size = 88.0, _edge = 18.0;

  @override
  State<VoiceBlob> createState() => VoiceBlobState();
}

class VoiceBlobState extends State<VoiceBlob> {
  /// Where it was put, until the app ends: as parts of the free room.
  static Offset _at = const Offset(1, 1);

  Size get _room {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : MediaQuery.sizeOf(context);
  }

  Rect _place(Size room) {
    const edge = VoiceBlob._edge, size = VoiceBlob.size;
    return Offset(
          edge + _at.dx * (room.width - size - 2 * edge).clamp(0, double.infinity),
          edge + _at.dy * (room.height - size - 2 * edge - widget.above).clamp(0, double.infinity),
        ) &
        const Size.square(size);
  }

  /// On the screen: the chat goes in there when it is made small. Null without a talk.
  Rect? get place {
    final box = context.findRenderObject();
    final talks = switch (widget.desk) {
      null => widget.voice.step != null,
      final d => widget.voice.on(d),
    };
    if (!talks || box is! RenderBox || !box.hasSize) return null;
    return _place(box.size).shift(box.localToGlobal(Offset.zero));
  }

  void _move(Offset by) => setState(() {
    final room = _room, free = Size(room.width - VoiceBlob.size - 36, room.height - VoiceBlob.size - 36 - widget.above);
    double to(double at, double by, double free) => free <= 0 ? at : (at + by / free).clamp(0, 1).toDouble();
    _at = Offset(to(_at.dx, by.dx, free.width), to(_at.dy, by.dy, free.height));
  });

  void _news() {
    if (widget.voice.problem case final why?) {
      widget.voice.problem = null;
      // Not while something is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? ScaffoldMessenger.of(context).say(why) : null);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.voice.addListener(_news);
  }

  @override
  void dispose() {
    widget.voice.removeListener(_news);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.voice,
    builder: (context, _) {
      final voice = widget.voice, desk = widget.desk;
      if (!widget.small || desk == null || !voice.on(desk)) return const SizedBox.expand();
      return LayoutBuilder(
        builder: (context, room) => Stack(
          children: [
            Positioned.fromRect(
              rect: _place(room.biggest),
              child: FloatingOrb(
                mood: _mood(voice.step),
                level: voice.level,
                label: 'Open the chat',
                onTap: widget.onOpen,
                onMove: _move,
              ),
            ),
          ],
        ),
      );
    },
  );
}
