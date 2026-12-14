// Run with the preceding implementation exported to baseline.dart (see README).
import 'baseline.dart' as before;
import '../../scribe_me_app/lib/core/services/scene_clips.dart';

void main() {
  final groups = ['standard','punctuated','uncertain','question'];
  final slots = [('قدامك','ahead'),('على يمينك','right'),('على شمالك','left')];
  final oldHits = List.filled(groups.length,0);
  final newHits = List.filled(groups.length,0);
  final nouns = SceneClips.objects;
  for (var i=0; i<nouns.length; ++i) {
    if (nouns[i] != before.SceneClips.objects[i]) throw StateError('Changed IDs');
    for (final (side,key) in slots) {
      final line = '$side ${nouns[i]}';
      final path = 'assets/audio/scene_${key}_$i.mp3';
      final cases = <(String,String?)>[
        ('$line.',path),('$side، فيه ${nouns[i]}!',path),
        ('ممكن يكون $line.',null),('$line؟',null),
      ];
      for (var j=0; j<cases.length; ++j) {
        final (input,expected) = cases[j];
        if (before.SceneClips.asset(input)==expected) oldHits[j]++;
        if (SceneClips.asset(input)==expected) newHits[j]++;
      }
    }
  }
  print('template,total,correct_131,correct_140');
  for (var j=0; j<groups.length; ++j) {
    print('${groups[j]},${nouns.length*slots.length},${oldHits[j]},${newHits[j]}');
  }
}
