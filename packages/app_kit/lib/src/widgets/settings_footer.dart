import 'package:cupertino_ui/cupertino_ui.dart';

import 'settings_section.dart';

/// Blocks shown under a list of options. Mix them in any order.
sealed class SettingsFooter extends StatelessWidget {
  const SettingsFooter({super.key});
}

/// Small gray explanation, like an iOS section footer.
final class FooterText extends SettingsFooter {
  const FooterText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(
            kSectionMargin + kRowPadding, 8, kSectionMargin + kRowPadding, 0),
        child: Text(
          text,
          style: CupertinoTheme.of(context).textTheme.textStyle.copyWith(
                fontSize: 13,
                color: CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context),
              ),
        ),
      );
}

/// Full-width illustration, e.g. FooterImage(AssetImage('assets/help/lane.png')).
final class FooterImage extends SettingsFooter {
  const FooterImage(this.image, {super.key, this.semanticLabel});

  final ImageProvider image;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(kSectionMargin, 12, kSectionMargin, 0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image(
            image: image,
            width: double.infinity,
            fit: BoxFit.fitWidth,
            semanticLabel: semanticLabel,
          ),
        ),
      );
}
