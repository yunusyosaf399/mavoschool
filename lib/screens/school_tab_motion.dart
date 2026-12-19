import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Shared transition timing for school module tabs.
const schoolTabDuration = Duration(milliseconds: 600);
const schoolTabCurve = Curves.easeInOutCubic;

/// PageView still follows the finger during a drag. Its release uses a
/// softer, critically damped spring instead of snapping to the next tab.
class SchoolTabPhysics extends ScrollPhysics {
  const SchoolTabPhysics({super.parent});

  @override
  SchoolTabPhysics applyTo(ScrollPhysics? ancestor) =>
      SchoolTabPhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring =>
      SpringDescription.withDampingRatio(mass: 1, stiffness: 100, ratio: 1);
}

/// For expensive tabs that must not mount every page or subscribe to all
/// collections. Retain just the outgoing page during the transition.
class SchoolSlidingTab extends StatefulWidget {
  const SchoolSlidingTab({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<SchoolSlidingTab> createState() => _SchoolSlidingTabState();
}

class _SchoolSlidingTabState extends State<SchoolSlidingTab> {
  double _direction = 1;

  @override
  void didUpdateWidget(covariant SchoolSlidingTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _direction = widget.index > oldWidget.index ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero : schoolTabDuration;
    final index = widget.index;
    final direction = _direction;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: schoolTabCurve,
        switchOutCurve: schoolTabCurve,
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.expand,
          children: [
            if (previous.isNotEmpty)
              IgnorePointer(child: ExcludeFocus(child: ExcludeSemantics(
                child: previous.last,
              ))),
            if (current != null) current,
          ],
        ),
        transitionBuilder: (child, animation) {
          final childIndex = (child.key! as ValueKey<int>).value;
          final from = childIndex == index
              ? direction : childIndex < index ? -1.0 : 1.0;
          return SlideTransition(
            position: animation.drive(Tween<Offset>(
              begin: Offset(from, 0), end: Offset.zero,
            )),
            child: child,
          );
        },
        child: KeyedSubtree(key: ValueKey<int>(index), child: widget.child),
      ),
    );
  }
}

/// For tabs that deliberately keep their state, such as student filters
/// and the promotion form. Hidden panes stay mounted but cannot receive input.
class SchoolRetainedTabs extends StatefulWidget {
  const SchoolRetainedTabs({super.key, required this.index,
    required this.children, this.onSwipe});
  final int index;
  final List<Widget> children;
  final ValueChanged<int>? onSwipe;

  @override
  State<SchoolRetainedTabs> createState() => _SchoolRetainedTabsState();
}

class _SchoolRetainedTabsState extends State<SchoolRetainedTabs> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero : schoolTabDuration;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: widget.onSwipe == null ? null : (_) => _drag = 0,
      onHorizontalDragUpdate: widget.onSwipe == null ? null : (details) {
        _drag += details.primaryDelta ?? 0;
      },
      onHorizontalDragEnd: widget.onSwipe == null ? null : (details) {
        final speed = details.primaryVelocity ?? 0;
        final direction = _drag < -70 || speed < -350 ? 1
            : _drag > 70 || speed > 350 ? -1 : 0;
        _drag = 0;
        final target = widget.index + direction;
        if (direction != 0 && target >= 0 && target < widget.children.length) {
          widget.onSwipe?.call(target);
        }
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: widget.index.toDouble(),
          end: widget.index.toDouble()),
        duration: duration,
        curve: schoolTabCurve,
        builder: (context, position, _) => ClipRect(child: Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              Offstage(
                key: ValueKey<int>(i),
                offstage: (i - position).abs() >= 1,
                child: TickerMode(
                  enabled: (i - position).abs() < 1,
                  child: IgnorePointer(
                    ignoring: i != widget.index,
                    child: ExcludeFocus(
                      excluding: i != widget.index,
                      child: ExcludeSemantics(
                        excluding: i != widget.index,
                        child: FractionalTranslation(
                          translation: Offset(i - position, 0),
                          child: widget.children[i],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        )),
      ),
    );
  }
}
