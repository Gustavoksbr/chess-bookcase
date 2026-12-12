import 'package:flutter/material.dart';

import '../engine/engine.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../i18n.dart';

class EngineSettingsScreen extends StatefulWidget {
  const EngineSettingsScreen({super.key});

  @override
  State<EngineSettingsScreen> createState() => _EngineSettingsScreenState();
}

class _EngineSettingsScreenState extends State<EngineSettingsScreen> {
  final s = AppSettings.instance;
  final nnue = NnueService.instance;
  bool _hasNet = false;
  bool _changed = false;
  EngineFlavor? _flavorAtOpen;

  @override
  void initState() {
    super.initState();
    _flavorAtOpen = s.engineFlavor;
    s.addListener(_refresh);
    nnue.addListener(_refreshNet);
    _refreshNet();
  }

  @override
  void dispose() {
    s.removeListener(_refresh);
    nnue.removeListener(_refreshNet);
    final engine = EngineController.instance;
    if (!s.engineEnabled) {
      engine.shutdown();
    } else if (s.engineFlavor != _flavorAtOpen) {
      engine.restart();
    } else if (_changed) {
      engine.refresh();
    }
    super.dispose();
  }

  void _refresh() {
    _changed = true;
    if (mounted) setState(() {});
  }

  Future<void> _refreshNet() async {
    final has = await nnue.isDownloaded();
    if (mounted) setState(() => _hasNet = has);
  }

  @override
  Widget build(BuildContext context) {
    final hashIdx = AppSettings.hashOptions.indexOf(s.hashMb).clamp(0, AppSettings.hashOptions.length - 1);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Motor de análise'))),
      body: ListView(
        padding: const EdgeInsets.only(top: 14, bottom: 32),
        children: [
          Panel(
            child: Row(
              children: [
                const Icon(Icons.memory, color: AppColors.accent, size: 30),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Stockfish ligado'),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
                      SizedBox(height: 2),
                      Text(tr('Roda no próprio celular, sem internet'), style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
                Switch(value: s.engineEnabled, onChanged: (v) => s.engineEnabled = v),
              ],
            ),
          ),
          SectionHeader(tr('Versão do motor')),
          Panel(
            padding: EdgeInsets.zero,
            child: RadioGroup<EngineFlavor>(
              groupValue: s.engineFlavor,
              onChanged: (v) {
                if (v == EngineFlavor.full && !_hasNet) {
                  toast(context, tr('Baixe a rede neural completa primeiro (botão abaixo).'), important: true);
                  return;
                }
                if (v != null) s.engineFlavor = v;
              },
              child: Column(
                children: [
                  RadioListTile<EngineFlavor>(
                    value: EngineFlavor.light,
                    title: Text(tr('Stockfish 19 · lite')),
                    subtitle: Text(tr('Já vem no app · mais leve, gasta menos bateria')),
                  ),
                  const Divider(height: 1),
                  RadioListTile<EngineFlavor>(
                    value: EngineFlavor.full,
                    title: Text(tr('Stockfish 19 · rede completa')),
                    subtitle: Text(tr(_hasNet
                        ? 'Mais forte · rede baixada'
                        : 'Mais forte · requer baixar ${NnueService.sizeMb} MB uma única vez')),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: _netControls(),
                  ),
                ],
              ),
            ),
          ),
          SectionHeader(tr('Cálculo')),
          Panel(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            child: Column(
              children: [
                _slider('Linhas simultâneas (MultiPV)', '${s.multiPv}', s.multiPv.toDouble(), 1, 5,
                    (v) => s.multiPv = v.round()),
                _slider('Threads da CPU', '${s.threads} de ${s.maxThreads}', s.threads.toDouble(), 1,
                    s.maxThreads.toDouble(), (v) => s.threads = v.round()),
                _slider('Memória (hash)', '${s.hashMb} MB', hashIdx.toDouble(), 0,
                    (AppSettings.hashOptions.length - 1).toDouble(), (v) => s.hashMb = AppSettings.hashOptions[v.round()]),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Análise infinita')),
                  subtitle: Text(tr('Sem limite de profundidade (padrão: $kDepthLimit)')),
                  value: s.infinite,
                  onChanged: (v) => s.infinite = v,
                ),
              ],
            ),
          ),
          SectionHeader(tr('No tabuleiro')),
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Seta do melhor lance')),
                  value: s.showArrow,
                  onChanged: (v) => s.showArrow = v,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Barra de avaliação')),
                  value: s.showEvalBar,
                  onChanged: (v) => s.showEvalBar = v,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Ligar ao abrir uma partida')),
                  value: s.engineOnOpen,
                  onChanged: (v) => s.engineOnOpen = v,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _netControls() {
    if (nnue.progress != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: nnue.progress),
          const SizedBox(height: 6),
          Text(tr('Baixando… ${(nnue.progress! * 100).round()}%'), style: const TextStyle(fontSize: 12)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (nnue.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(tr(nnue.error!), style: const TextStyle(color: AppColors.loss, fontSize: 12)),
          ),
        if (_hasNet)
          TextButton.icon(
            onPressed: () async {
              if (s.engineFlavor == EngineFlavor.full) s.engineFlavor = EngineFlavor.light;
              await nnue.delete();
            },
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(tr('Apagar rede completa')),
          )
        else
          OutlinedButton.icon(
            onPressed: nnue.download,
            icon: const Icon(Icons.download, size: 18),
            label: Text(tr('Baixar rede completa')),
          ),
      ],
    );
  }

  Widget _slider(String label, String value, double v, double min, double max, ValueChanged<double> onChanged) {
    final divisions = (max - min).round();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: Text(tr(label), style: const TextStyle(fontSize: 14, color: AppColors.textStrong))),
              Text(tr(value), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
            ],
          ),
          Slider(
            value: v.clamp(min, max),
            min: min,
            max: max <= min ? min + 1 : max,
            divisions: divisions < 1 ? 1 : divisions,
            onChanged: max <= min ? null : onChanged,
          ),
        ],
      ),
    );
  }
}
