import 'chess/pgn_io.dart';
import 'db/library_db.dart';
import 'db/models.dart';
import 'prep/prep_filter.dart' show folderMeta, setFolderMeta;

/// Dados que as partidas da pasta (e das subpastas) recebem automaticamente.
/// Cada partida pode depois ter valores próprios, fora do padrão.
class FolderDefaults {
  FolderDefaults({
    this.event = true,
    this.site = true,
    this.time = true,
    this.autoRound = false,
    this.base = '',
    this.inc = '',
    this.speed = '',
  });

  bool event;
  bool site;
  bool time;

  /// Numera a rodada da partida nova (maior rodada da pasta + 1).
  bool autoRound;

  /// Ritmo: minutos, incremento em segundos e tipo (Clássico, Rápido…).
  String base;
  String inc;
  String speed;

  String get timeLabel {
    if (base.isEmpty) return speed;
    final t = '$base min${inc.isNotEmpty && inc != '0' ? ' + $inc s' : ''}';
    return speed.isEmpty ? t : '$t · $speed';
  }

  factory FolderDefaults.of(Folder f) {
    final m = folderMeta(f)['defaults'];
    final d = FolderDefaults();
    if (m is Map) {
      d
        ..event = m['event'] != false
        ..site = m['site'] != false
        ..time = m['time'] != false
        ..autoRound = m['autoRound'] == true
        ..base = '${m['base'] ?? ''}'
        ..inc = '${m['inc'] ?? ''}'
        ..speed = '${m['speed'] ?? ''}';
    } else {
      // pastas antigas: ritmo escrito livre, ex.: "90 min + 30 s"
      final r = RegExp(r'(\d+)\D+(\d+)').firstMatch(f.timeControl);
      if (r != null) {
        d.base = r.group(1)!;
        d.inc = r.group(2)!;
        d.speed = speedFor(int.parse(d.base) * 60, int.parse(d.inc));
      }
    }
    return d;
  }

  void saveTo(Folder f) {
    final m = folderMeta(f);
    m['defaults'] = {
      'event': event,
      'site': site,
      'time': time,
      'autoRound': autoRound,
      'base': base,
      'inc': inc,
      'speed': speed,
    };
    setFolderMeta(f, m);
    f.timeControl = timeLabel;
  }
}

/// Preenche os campos vazios da partida com os padrões das pastas acima dela
/// (a pasta mais próxima tem prioridade).
Future<void> applyFolderDefaults(GameRecord g, {bool includeRound = true}) async {
  final db = LibraryDb.instance;
  final path = await db.folderPath(g.folderId);
  var roundDone = false;
  for (final f in path.reversed) {
    final d = FolderDefaults.of(f);
    if (d.event && g.event.isEmpty && f.event.isNotEmpty) g.event = f.event;
    if (d.site && g.site.isEmpty && f.site.isNotEmpty) g.site = f.site;
    if (d.time && g.timeInitial.isEmpty && d.base.isNotEmpty) {
      g.timeInitial = d.base;
      g.timeIncrement = d.inc;
    }
    if (d.time && g.speed.isEmpty && d.speed.isNotEmpty) g.speed = d.speed;
    if (includeRound && !roundDone && d.autoRound && g.round.isEmpty && g.folderId != null) {
      roundDone = true;
      var max = 0;
      for (final other in await db.games(g.folderId)) {
        if (other.id == g.id) continue;
        final m = RegExp(r'\d+').firstMatch(other.round);
        if (m != null && int.parse(m.group(0)!) > max) max = int.parse(m.group(0)!);
      }
      g.round = '${max + 1}';
    }
  }
}
