import 'dart:async';

import 'package:flutter/material.dart';
import 'package:papilio/data/api.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/home.dart';
import 'package:papilio/ui/pairing.dart';
import 'package:papilio/ui/parts.dart';

class PapilioApp extends StatefulWidget {
  const PapilioApp({super.key, required this.library, this.links});
  final Library library;

  /// Links that opened the app, the first one included.
  final Stream<Uri>? links;

  @override
  State<PapilioApp> createState() => _PapilioAppState();
}

class _PapilioAppState extends State<PapilioApp> with WidgetsBindingObserver {
  final _nav = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _links;
  String? _said;
  late Door _door = widget.library.door;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.library.addListener(_changed);
    _links = widget.links?.listen(_link);
    widget.library.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.library.removeListener(_changed);
    _links?.cancel();
    super.dispose();
  }

  /// When the key is refused, whatever is open closes over the pairing screen.
  void _changed() {
    if (_door == widget.library.door) return;
    setState(() => _door = widget.library.door);
    if (_door == Door.closed) _nav.currentState?.popUntil((r) => r.isFirst);
  }

  Future<void> _link(Uri uri) async {
    final link = readPairingLink('$uri');
    final said = link == null ? 'That link is not complete.' : await widget.library.pair(link.base, link.code);
    if (mounted) setState(() => _said = said);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        widget.library.toFront();
      case AppLifecycleState.inactive:
        widget.library.fromFront();
      case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        widget.library.toBackground();
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Papilio',
        navigatorKey: _nav,
        debugShowCheckedModeBanner: false,
        theme: theme,
        home: Ground(
          child: ListenableBuilder(
            listenable: widget.library,
            builder: (context, _) => switch (widget.library.door) {
              Door.unknown => const SizedBox(),
              Door.closed => PairingScreen(library: widget.library, said: _said),
              Door.open => Home(library: widget.library),
            },
          ),
        ),
      );
}
