import 'package:cupertino_ui/cupertino_ui.dart';

import '../l10n/l10n.dart';
import '../shell/content_navigator.dart';
import 'settings_section.dart';
import 'value_line.dart';

/// Body of a child page: back button and title, then any widgets in any
/// order (sections, rows, footers, buttons...). Rebuilt when [listenable]
/// changes.
class ContentPage extends StatelessWidget {
  const ContentPage({
    super.key,
    required this.title,
    required this.listenable,
    required this.children,
  });

  final String title;
  final Listenable listenable;
  final List<Widget> Function(BuildContext context) children;

  /// Left edge of option labels; the page title lines up with it.
  static const _titleInset = kSectionMargin + kRowPadding + kCheckmarkWidth;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(context),
          Expanded(
            child: ListenableBuilder(
              listenable: listenable,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: children(context),
              ),
            ),
          ),
        ],
      );

  /// The whole bar goes back: the chevron and the title.
  Widget _header(BuildContext context) => Semantics(
        button: true,
        label: context.tr('common.back'),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                SizedBox(
                  width: _titleInset,
                  child: Padding(
                    padding: const EdgeInsets.only(left: kSectionMargin + kRowPadding),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Icon(
                        CupertinoIcons.chevron_left,
                        size: 22,
                        color: CupertinoTheme.of(context).primaryColor,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: kSectionMargin),
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CupertinoTheme.of(context).textTheme.navTitleTextStyle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Name, gray value and chevron; opens a [ContentPage] with free content.
class PageRow extends StatelessWidget {
  const PageRow({
    super.key,
    required this.title,
    required this.listenable,
    required this.children,
    this.value = '',
    this.pageTitle,
  });

  final String title;

  /// Summary shown outside, e.g. "On". The parent rebuilds it.
  final String value;

  /// Defaults to [title].
  final String? pageTitle;
  final Listenable listenable;
  final List<Widget> Function(BuildContext context) children;

  @override
  Widget build(BuildContext context) => SettingsRow(
        onTap: () => pushContentPage<void>(
          context,
          (_) => ContentPage(
            title: pageTitle ?? title,
            listenable: listenable,
            children: children,
          ),
        ),
        child: ValueLine(title: title, value: value, icon: CupertinoIcons.chevron_right),
      );
}
