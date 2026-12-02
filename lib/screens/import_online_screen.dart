import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/library_db.dart';
import '../library_actions.dart';
import '../online_import.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';

/// Importa coleções/partidas do Chess.com e estudos/partidas do Lichess.
class ImportOnlineScreen extends StatefulWidget {
  const ImportOnlineScreen({super.key, required this.folderId});
  final int? folderId;

  @override
  State<ImportOnlineScreen> createState() => _ImportOnlineScreenState();
}

class _ImportOnlineScreenState extends State<ImportOnlineScreen> {
  final _input = TextEditingController();
  late final _me = TextEditingController(text: AppSettings.instance.myNames);
  OnlineSource _source = OnlineSource.chesscom;
  int _max = 20;
  bool _newFolder = true;
  bool _busy = false;
  String? _error;
  String _folderName = 'Biblioteca';

  bool get _looksLikeUser {
    final t = _input.text.trim();
    return t.isNotEmpty && !t.contains('/') && !t.contains('.');
  }

  @override
  void initState() {
    super.initState();
    LibraryDb.instance.folderName(widget.folderId).then((n) {
      if (n != null && mounted) setState(() => _folderName = n);
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _me.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    AppSettings.instance.myNames = _me.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    final importer = OnlineImporter();
    try {
      final result = await importer.fetch(_input.text, userSource: _source, maxGames: _max);
      int? target = widget.folderId;
      if (_newFolder) {
        target = await LibraryDb.instance.ensureFolder(widget.folderId, result.title);
      }
      final ids = await importPgnText(result.pgn, target, extraNames: result.myNames);
      if (!mounted) return;
      if (ids.isEmpty) {
        setState(() => _error = lastImportSkipped > 0
            ? 'Nada novo: as $lastImportSkipped partidas já estavam salvas aqui.'
            : 'Baixei os dados, mas não encontrei partidas válidas.');
        return;
      }
      toast(context, '${ids.length} importada(s)${lastImportSkipped > 0 ? ' · $lastImportSkipped já existiam' : ''}.', important: true);
      // Devolve a pasta criada (para abrir) ou true.
      Navigator.of(context).pop<Object>(_newFolder && target != null ? target : true);
    } on ImportException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Algo deu errado: $e');
    } finally {
      importer.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Importar do Chess.com / Lichess',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            Text('em $_folderName',
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
          ],
        ),
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.only(top: 12, bottom: 32),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Link ou usuário', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _input,
                    onChanged: (_) => setState(() {}),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    style: const TextStyle(fontSize: 14, color: AppColors.textStrong),
                    decoration: InputDecoration(
                      hintText: 'chess.com/analysis/collection/… ou lichess.org/study/…',
                      suffixIcon: IconButton(
                        tooltip: 'Colar',
                        icon: const Icon(Icons.content_paste),
                        onPressed: () async {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          if (data?.text != null) setState(() => _input.text = data!.text!.trim());
                        },
                      ),
                    ),
                  ),
                  if (_looksLikeUser) ...[
                    const SizedBox(height: 12),
                    Text('Últimas partidas do usuário "${_input.text.trim()}" no:',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    const SizedBox(height: 6),
                    SegmentedButton<OnlineSource>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: OnlineSource.chesscom, label: Text('Chess.com')),
                        ButtonSegment(value: OnlineSource.lichess, label: Text('Lichess')),
                      ],
                      selected: {_source},
                      onSelectionChanged: (s) => setState(() => _source = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Text('Quantidade', style: TextStyle(fontSize: 13)),
                        Expanded(
                          child: Slider(
                            value: _max.toDouble(),
                            min: 5,
                            max: 100,
                            divisions: 19,
                            label: '$_max',
                            onChanged: (v) => setState(() => _max = v.round()),
                          ),
                        ),
                        Text('$_max', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Criar uma pasta com o nome da coleção', style: TextStyle(fontSize: 14)),
                    subtitle: Text('Dentro de "$_folderName"', style: const TextStyle(fontSize: 12)),
                    value: _newFolder,
                    onChanged: (v) => setState(() => _newFolder = v),
                  ),
                  const SizedBox(height: 4),
                  LabeledField(
                    label: 'Seus nomes nas partidas (separados por vírgula)',
                    controller: _me,
                    hint: 'Ex.: Gustavo Kenzo Salesi, Gustavoksbr',
                  ),
                  const SizedBox(height: 4),
                  const Text('Usado para marcar com que cor você jogou e calcular o placar da pasta.',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline, size: 18, color: AppColors.loss),
                        const SizedBox(width: 8),
                        Expanded(child: Text(_error!, style: const TextStyle(color: AppColors.loss, fontSize: 13))),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _input.text.trim().isEmpty || _busy ? null : _run,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    icon: _busy
                        ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.cloud_download_outlined),
                    label: Text(_busy ? 'Baixando…' : 'Importar'),
                  ),
                ],
              ),
            ),
            const SectionHeader('O que dá para importar'),
            const _Help(
              icon: Icons.collections_bookmark_outlined,
              title: 'Coleção da biblioteca do Chess.com',
              text: 'Na coleção, toque em Compartilhar e copie o link (ou copie o endereço da página). '
                  'A coleção precisa estar compartilhada por link ou pública.',
            ),
            const _Help(
              icon: Icons.school_outlined,
              title: 'Estudo do Lichess',
              text: 'lichess.org/study/… importa todos os capítulos; o link de um capítulo importa só ele. '
                  'O estudo precisa ser público ou não listado.',
            ),
            const _Help(
              icon: Icons.sports_esports_outlined,
              title: 'Partida do Lichess',
              text: 'Ex.: lichess.org/abcd1234.',
            ),
            const _Help(
              icon: Icons.person_outline,
              title: 'Usuário (Chess.com ou Lichess)',
              text: 'Digite só o nome de usuário para trazer as últimas partidas.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Help extends StatelessWidget {
  const _Help({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: AppColors.accent),
      title: Text(title, style: const TextStyle(fontSize: 14, color: AppColors.textStrong)),
      subtitle: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}
