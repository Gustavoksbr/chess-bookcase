import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../chess/openings.dart';
import '../db/library_db.dart';
import '../i18n.dart';
import 'opponents.dart';
import '../settings.dart';
import '../crash_log.dart';

/// Download das partidas num serviço do Android com notificação: continua mesmo
/// com o app fechado. O app só manda comandos e mostra o progresso que recebe.

const _iconMeta = NotificationIcon(metaDataName: 'rookcase.NOTIFICATION_ICON', backgroundColor: Color(0xFFA8774A));

// ------------------------------------------------------------------ app

class DownloadService implements DownloadRemote {
  DownloadService._();
  static final DownloadService instance = DownloadService._();

  bool _ready = false;

  /// Chamado no início do app.
  void init() {
    if (!Platform.isAndroid) return;
    try {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'downloads',
          channelName: tr('Downloads de partidas'),
          channelDescription: tr('Progresso ao baixar partidas do Chess.com, do Lichess e de transmissões.'),
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      FlutterForegroundTask.addTaskDataCallback(_onData);
      _ready = true;
      PrepDownloads.instance.remote = this;
      // se o serviço já estava rodando (app reaberto), pede o estado atual
      FlutterForegroundTask.isRunningService.then((on) {
        if (on) send({'cmd': 'hello'});
      });
    } catch (e) {
      debugPrint('serviço de download indisponível: $e');
    }
  }

  void _onData(Object data) {
    try {
      final j = data is String ? jsonDecode(data) : data;
      if (j is Map && j['states'] is Map) {
        PrepDownloads.instance.applyRemote(Map<String, dynamic>.from(j['states'] as Map));
      }
    } catch (_) {}
  }

  @override
  void send(Map<String, dynamic> msg) => FlutterForegroundTask.sendDataToTask(jsonEncode(msg));

  @override
  Future<bool> start(int folderId) async {
    if (!_ready) return false;
    try {
      // Android 13+: pede para mostrar a notificação (sem ela o download segue igual)
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (!await FlutterForegroundTask.isRunningService) {
        final r = await FlutterForegroundTask.startService(
          serviceId: 701,
          serviceTypes: [ForegroundServiceTypes.dataSync],
          notificationTitle: tr('Baixando partidas'),
          notificationText: tr('Começando…'),
          notificationIcon: _iconMeta,
          callback: downloadTaskCallback,
        );
        if (r is ServiceRequestFailure) return false;
        // espera o serviço ficar pronto para receber o comando
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      send({'cmd': 'start', 'id': folderId});
      return true;
    } catch (e) {
      debugPrint('não deu para iniciar o serviço: $e');
      return false;
    }
  }
}

// --------------------------------------------------------------- serviço

@pragma('vm:entry-point')
void downloadTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_DownloadTask());
}

class _DownloadTask extends TaskHandler {
  final _pending = <int>[];
  bool _ready = false;
  Timer? _idle;
  Timer? _notify;

  PrepDownloads get _dl => PrepDownloads.instance;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
    } catch (_) {}
    try {
      // este processo é separado do app: carrega as configurações e o registro de erros
      await AppSettings.instance.load();
      setLang(AppSettings.instance.lang ?? 'pt');
      await CrashLog.init();
    } catch (_) {}
    await Openings.instance.load();
    await LibraryDb.instance.db; // abre o banco neste processo
    _dl.remote = null; // aqui o trabalho roda de verdade
    _dl.addListener(_changed);
    _ready = true;
    for (final id in _pending) {
      await _start(id);
    }
    _pending.clear();
  }

  Future<void> _start(int id) async {
    final f = await LibraryDb.instance.folder(id);
    if (f != null) _dl.start(f);
  }

  @override
  void onReceiveData(Object data) {
    final j = data is String ? jsonDecode(data) : data;
    if (j is! Map) return;
    final id = (j['id'] as num?)?.toInt();
    switch (j['cmd']) {
      case 'start':
        if (id == null) return;
        _idle?.cancel();
        if (_ready) {
          _start(id);
        } else {
          _pending.add(id);
        }
      case 'pause':
        if (id != null) _dl.pause(id);
      case 'hello':
        _send();
    }
  }

  void _changed() {
    _send();
    // a notificação muda no máximo a cada meio segundo
    _notify ??= Timer(const Duration(milliseconds: 500), () {
      _notify = null;
      _updateNotification();
    });
  }

  void _send() => FlutterForegroundTask.sendDataToMain(jsonEncode({'states': _dl.snapshot()}));

  void _updateNotification() {
    final all = _dl.allStates.toList();
    final running = all.where((s) => s.running).toList();
    final paused = all.where((s) => !s.running && s.paused).toList();
    _idle?.cancel();
    if (running.isNotEmpty) {
      final st = running.first;
      final title = running.length == 1
          ? 'Baixando partidas · ${st.label}'
          : 'Baixando partidas de ${running.length} oponentes';
      final text = running.length == 1
          ? '${st.message.replaceAll('…', '')} · ${st.added} novas'
          : running.map((s) => '${s.label}: ${s.added}').join(' · ');
      FlutterForegroundTask.updateService(
        notificationTitle: tr(title),
        notificationText: tr(text),
        notificationIcon: _iconMeta,
        notificationButtons: [
          NotificationButton(id: 'pause', text: tr('Pausar')),
          NotificationButton(id: 'open', text: tr('Abrir')),
        ],
      );
      return;
    }
    if (paused.isNotEmpty) {
      final added = paused.fold<int>(0, (n, s) => n + s.added);
      FlutterForegroundTask.updateService(
        notificationTitle: tr('Pausado · ${paused.map((s) => s.label).join(', ')}'),
        notificationText: tr('$added novas salvas até aqui. Continua de onde parou.'),
        notificationIcon: _iconMeta,
        notificationButtons: [
          NotificationButton(id: 'resume', text: tr('Continuar')),
          NotificationButton(id: 'dismiss', text: tr('Dispensar')),
        ],
      );
      // pausado e esquecido: o serviço sai sozinho depois de um tempo
      _idle = Timer(const Duration(minutes: 30), FlutterForegroundTask.stopService);
      return;
    }
    final added = all.fold<int>(0, (n, s) => n + s.added);
    final skipped = all.fold<int>(0, (n, s) => n + s.skipped);
    final errors = all.expand((s) => s.errors).toList();
    FlutterForegroundTask.updateService(
      notificationTitle: tr(errors.isEmpty
          ? 'Concluído · ${all.map((s) => s.label).toSet().join(', ')}'
          : 'Parou com erro · ${errors.first}'),
      notificationText: tr(errors.isEmpty
          ? '$added novas${skipped > 0 ? ' · $skipped já estavam salvas' : ''} · árvore pronta'
          : '$added salvas. Abra o app e toque em Atualizar para continuar.'),
      notificationIcon: _iconMeta,
      notificationButtons: [
        NotificationButton(id: 'open', text: tr('Abrir')),
        NotificationButton(id: 'dismiss', text: tr('OK')),
      ],
    );
    // a notificação de concluído fica alguns minutos e o serviço encerra
    _idle = Timer(const Duration(minutes: 3), FlutterForegroundTask.stopService);
  }

  @override
  void onNotificationButtonPressed(String id) {
    switch (id) {
      case 'pause':
        for (final st in _dl.allStates.where((s) => s.running)) {
          st.pauseRequested = true;
          st.message = 'Pausando…';
        }
        _changed();
      case 'resume':
        _resumePaused();
      case 'open':
        FlutterForegroundTask.launchApp();
      case 'dismiss':
        FlutterForegroundTask.stopService();
    }
  }

  Future<void> _resumePaused() async {
    final roots = _dl.allStates.where((s) => s.paused && s.rootId != 0).map((s) => s.rootId).toSet();
    for (final id in roots) {
      await _start(id);
    }
  }

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _idle?.cancel();
    _notify?.cancel();
    // se o serviço for encerrado no meio, o próximo Atualizar continua de onde parou
    for (final st in _dl.allStates.where((s) => s.running)) {
      st.pauseRequested = true;
    }
  }
}
