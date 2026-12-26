import 'package:cupertino_ui/cupertino_ui.dart';

Color secondaryColor(BuildContext context) =>
    CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context);

/// Name on the left; gray value then icon on the far right.
class ValueLine extends StatelessWidget {
  const ValueLine({super.key, required this.title, required this.value, required this.icon});

  final String title;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(child: Text(title, maxLines: 3)),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.42),
              child: Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(color: secondaryColor(context)),
              ),
            ),
            const SizedBox(width: 6),
            Icon(icon, size: 16, color: secondaryColor(context)),
          ],
        ),
      );
}
