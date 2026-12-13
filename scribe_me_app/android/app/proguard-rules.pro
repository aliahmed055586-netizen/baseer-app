# R8 / ProGuard rules for the ScribeMe reimplementation.
#
# The Flutter engine reaches into these classes by name (from the manifest, from
# JNI, and from the plugin registry), so they must survive shrinking.

# Flutter embedding + plugin registrant
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# Host activity and the app-authored platform channel surface
-keep class com.scribe_me.app.MainActivity { *; }
-keep class com.scribe_me.app.MetaGlassesPlugin { *; }
-keep class com.scribe_me.app.LegacyBluetoothScoRouter { *; }

# Foreground services are instantiated by the framework from the manifest
-keep class com.scribe_me.app.AudioRecordingService { *; }
-keep class com.scribe_me.app.ScreenCaptureService { *; }
-keep class com.scribe_me.app.ScribeMeApplication { *; }

# Plugin classes referenced only from generated registrants
-keep class * extends io.flutter.plugin.common.MethodChannel$MethodCallHandler { *; }
-keep class * implements io.flutter.plugin.common.EventChannel$StreamHandler { *; }

# PDFBox is used for text extraction only. Android PdfRenderer handles images;
# the optional JPEG 2000 codec in PDFBox's JPX filter is not bundled.
-dontwarn com.gemalto.jp2.JP2Decoder
