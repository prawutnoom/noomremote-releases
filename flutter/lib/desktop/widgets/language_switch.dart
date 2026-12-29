import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Thai or English for every window, small enough to stay out of the way.
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({Key? key}) : super(key: key);

  /// Follows Windows until one is chosen, as `src/lang.rs` does.
  static bool get _thai {
    final saved = bind.mainGetLocalOption(key: kCommConfKeyLang);
    return (saved.isEmpty || saved == defaultOptionLang ? localeName : saved)
        .toLowerCase()
        .startsWith('th');
  }

  static Future<void> _choose(String lang) async {
    await bind.mainSetLocalOption(key: kCommConfKeyLang, value: lang);
    reloadAllWindows();
    bind.mainChangeLanguage(lang: lang);
  }

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _language('th', _thai),
          const Text('|', style: TextStyle(fontSize: 11, color: MyTheme.muted)),
          _language('en', !_thai),
        ],
      );

  Widget _language(String lang, bool current) => InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: current ? null : () => _choose(lang),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          child: Text(lang.toUpperCase(),
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: current ? FontWeight.w600 : FontWeight.normal,
                  color: current ? null : MyTheme.muted)),
        ),
      );
}
