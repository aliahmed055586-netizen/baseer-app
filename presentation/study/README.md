# Egyptian phrase routing check

From the repository root at the 1.4.0 study revision, with Dart 3.9+:

```sh
git show daa1100:scribe_me_app/lib/core/services/scene_clips.dart > presentation/study/baseline.dart
dart presentation/study/compare.dart
```

Each template uses the same 120 object IDs and three direction labels, no audio or human subjects. Correct means the expected exact clip path for the first two templates, or no clip for the other two. This targeted regression check deliberately includes the punctuation the matcher was modified to accept. It does not estimate accuracy on natural input, recognition quality, clinical benefit or speed. Remove the generated baseline.dart after running.
