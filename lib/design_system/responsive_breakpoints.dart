import 'package:material_ui/material_ui.dart';

enum ScreenLayoutClass { phone, tablet, desktop }

class ResponsiveBreakpoints {
  ResponsiveBreakpoints._();

  static const double tabletMinWidth = 700;
  static const double desktopMinWidth = 1120;

  static ScreenLayoutClass of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return fromWidth(width);
  }

  static ScreenLayoutClass fromWidth(double width) {
    if (width >= desktopMinWidth) return ScreenLayoutClass.desktop;
    if (width >= tabletMinWidth) return ScreenLayoutClass.tablet;
    return ScreenLayoutClass.phone;
  }
}
