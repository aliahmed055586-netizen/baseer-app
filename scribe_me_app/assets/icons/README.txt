Drop your own icon assets here (SVG/PNG).

This directory is intentionally empty: the rebuild ships no artwork from the
studied application. Referenced from `pubspec.yaml` so `flutter pub get` and the
asset bundler see it. Reference an icon in Dart with:

    Image.asset('assets/icons/my_icon.png')
