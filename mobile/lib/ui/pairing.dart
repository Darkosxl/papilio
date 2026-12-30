import 'package:flutter/cupertino.dart';
import 'package:papilio/data/api.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/theme.dart';
import 'package:papilio/ui/parts.dart';

/// First start, or after the server stopped taking the key.
class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key, required this.library, this.said});
  final Library library;

  /// Why the link he opened did not work.
  final String? said;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _base = TextEditingController(), _code = TextEditingController();
  String? _said;
  bool _busy = false;

  @override
  void didUpdateWidget(PairingScreen old) {
    super.didUpdateWidget(old);
    if (widget.said != old.said) _said = null;
  }

  @override
  void dispose() {
    _base.dispose();
    _code.dispose();
    super.dispose();
  }

  /// The whole link pasted into either field fills both.
  void _split(String text) {
    final link = readPairingLink(text);
    if (link == null) return;
    _base.text = link.base;
    _code.text = link.code;
  }

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    final said = await widget.library.pair(_base.text, _code.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _said = said;
    });
  }

  @override
  Widget build(BuildContext context) {
    final said = _said ?? widget.said;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, top(context, 58), 22, 40 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageHead(
          kick: 'Papilio',
          title: 'Open the link you were given',
          line: 'It lets this phone in, once. Or paste what its page shows.',
        ),
        Padding(
          padding: const EdgeInsets.only(left: 56, top: 34),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _field('Address', _base, TextInputType.url),
            const SizedBox(height: 22),
            _field('Code', _code, TextInputType.visiblePassword),
            const SizedBox(height: 18),
            Tap(
              onTap: _open,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(alignment: Alignment.centerLeft, widthFactor: 1, heightFactor: 1, child: Lined('Let me in', style: sans(17, color: _busy ? ink3 : ink), offset: 5)),
              ),
            ),
            if (said != null)
              Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(top: 10), child: Text(said, style: sans(15, height: 1.35, color: ink2)))),
          ]),
        ),
      ]),
    );
  }

  Widget _field(String name, TextEditingController c, TextInputType type) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(child: Text(name.toUpperCase(), style: small)),
        Semantics(
          label: name,
          child: CupertinoTextField(
            controller: c,
            onChanged: _split,
            onSubmitted: (_) => _open(),
            keyboardType: type,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.none,
            style: sans(17),
            cursorColor: ink,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: ink3))),
          ),
        ),
      ]);
}
