import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/tr.dart';
import '../models/book_note.dart';
import '../services/connection.dart';
import '../services/note_service.dart';
import '../services/save_queue.dart';

/// "My notes" on the book page: write as many notes as you like,
/// each with an optional page number, then edit or delete them.
class BookNotesSection extends StatefulWidget {
  const BookNotesSection({required this.userBookId, super.key});

  /// Row id in user_books (the book must be on one of your shelves).
  final int userBookId;

  @override
  State<BookNotesSection> createState() => _BookNotesSectionState();
}

class _BookNotesSectionState extends State<BookNotesSection> {
  final _service = NoteService();
  final _body = TextEditingController();
  final _page = TextEditingController();

  List<BookNote> _notes = [];
  bool _loading = true;
  int _changes = 0; // counts your changes

  /// A new note has a temporary id (below 0) until Supabase gives it the
  /// real one. This maps one to the other.
  final _realIds = <int, int>{};
  int _nextTemporaryId = -1;
  int? _editingId; // the note being edited, if any

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _body.dispose();
    _page.dispose();
    super.dispose();
  }

  /// Shows the copy on this phone right away, then loads the latest.
  Future<void> _start() async {
    final saved = await _service.savedNotesFor(widget.userBookId);
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) {
      setState(() {
        _notes = saved;
        _loading = false;
      });
    }
    await _load();
  }

  Future<void> _load() async {
    try {
      await Connection.check();
      while (mounted) {
        await SaveQueue.idle;
        final before = _changes;
        final notes = await _service.notesFor(widget.userBookId);
        // You changed a note while this was loading: ask again.
        if (before != _changes || SaveQueue.busy) continue;
        if (mounted) setState(() => _notes = notes);
        return;
      }
    } catch (error) {
      if (!mounted) return;
      // Offline: the saved copy is already showing, so nothing to say.
      if (Connection.isProblem(error)) return;
      _showMessage('${tr(context, 'Could not load your notes:')} $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Shows [after] right away, then saves. If that fails, the notes go back
  /// to how they were and we say why. Returns whether it was saved.
  Future<bool> _change(
    List<BookNote> after,
    Future<void> Function() save,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = tr(context, 'Could not save your note:');
    final bookId = widget.userBookId;
    final before = _notes;
    try {
      // Known to be offline: say so without changing anything.
      if (Connection.offline.value) await Connection.check();
      if (!mounted) return false;
      _changes++;
      setState(() => _notes = after);
      await SaveQueue.add(save);
      // Bring the copy on this phone up to date too.
      mounted ? _load() : _service.notesFor(bookId).ignore();
      return true;
    } catch (error) {
      if (mounted) {
        _changes++;
        setState(() => _notes = before);
        _load();
      }
      // Also shows if you already left the page.
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('$failed ${Connection.describe(error)}')),
        );
      return false;
    }
  }

  int _realId(BookNote note) => _realIds[note.id] ?? note.id;

  /// Page order, notes without a page last (same as NoteService.notesFor).
  static List<BookNote> _sorted(Iterable<BookNote> notes) =>
      notes.toList()..sort((a, b) {
        if (a.page != b.page) {
          if (a.page == null) return 1;
          if (b.page == null) return -1;
          return a.page!.compareTo(b.page!);
        }
        return a.createdAt.compareTo(b.createdAt);
      });

  Future<bool> _addNote(String body, int? page, {DateTime? createdAt}) {
    final note = BookNote(
      id: _nextTemporaryId--,
      body: body,
      page: page,
      createdAt: createdAt ?? DateTime.now(),
    );
    // Read now: you may have left the page when it's this note's turn.
    final bookId = widget.userBookId;
    return _change(_sorted([..._notes, note]), () async {
      final saved = await _service.add(
        bookId,
        body,
        page: page,
        createdAt: createdAt,
      );
      _realIds[note.id] = saved.id;
    });
  }

  Future<void> _add() async {
    final body = _body.text.trim();
    final pageText = _page.text;
    if (body.isEmpty) return;
    FocusScope.of(context).unfocus();
    final saving = _addNote(body, int.tryParse(pageText.trim()));
    if (!Connection.offline.value) {
      _body.clear();
      _page.clear();
    }
    final ok = await saving;
    // Not saved: give the text back, unless you're already writing more.
    if (!ok && mounted && _body.text.isEmpty) {
      _body.text = body;
      _page.text = pageText;
    }
  }

  Future<void> _update(BookNote note, String body, int? page) async {
    final edited = BookNote(
      id: note.id,
      body: body.trim(),
      page: page,
      createdAt: note.createdAt,
    );
    final saving = _change(
      _sorted([for (final n in _notes) n.id == note.id ? edited : n]),
      () => _service.update(_realId(note), body, page: page),
    );
    // Offline, the editor stays open with what you typed.
    if (!Connection.offline.value) setState(() => _editingId = null);
    await saving;
  }

  void _delete(BookNote note) {
    final saving = _change([
      for (final n in _notes)
        if (n.id != note.id) n,
    ], () => _service.delete(_realId(note)));
    if (Connection.offline.value) return;
    // No pop-up: delete right away, with Undo in the message instead.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr(context, 'Note deleted.')),
          action: SnackBarAction(
            label: tr(context, 'Undo'),
            onPressed: () async {
              // Not deleted after all: nothing to bring back.
              if (!await saving || !mounted) return;
              await _addNote(note.body, note.page, createdAt: note.createdAt);
            },
          ),
        ),
      );
  }

  Future<void> _copy(BookNote note) async {
    final text = note.page == null
        ? note.body
        : '${note.body} (p. ${note.page})';
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _showMessage(tr(context, 'Note copied.'));
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.format_quote, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text(
                  tr(context, 'My notes'),
                  style: theme.textTheme.titleMedium,
                ),
                if (_notes.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${_notes.length}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            _composer(theme),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              for (final note in _notes) ...[
                const SizedBox(height: 12),
                _editingId == note.id
                    ? _NoteEditor(
                        key: ValueKey('edit-${note.id}'),
                        note: note,
                        onCancel: () => setState(() => _editingId = null),
                        onSave: (body, page) => _update(note, body, page),
                      )
                    : _NoteCard(
                        note: note,
                        onCopy: () => _copy(note),
                        onEdit: () => setState(() => _editingId = note.id),
                        onDelete: () => _delete(note),
                      ),
              ],
          ],
        ),
      ),
    );
  }

  /// The "write a note" box: text, optional page, Add note.
  Widget _composer(ThemeData theme) {
    return ListenableBuilder(
      listenable: _body,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _body,
            minLines: 2,
            maxLines: 6,
            maxLength: 500,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: tr(context, 'Passages That Stayed With Me'),
              filled: true,
              fillColor: theme.colorScheme.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          Row(
            children: [
              SizedBox(width: 110, child: _pageField(_page)),
              const Spacer(),
              FilledButton.icon(
                // The app theme makes buttons full width; not in a row.
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _body.text.trim().isEmpty ? null : _add,
                icon: const Icon(Icons.add),
                label: Text(tr(context, 'Add note')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Small "p." box for the optional page number.
Widget _pageField(TextEditingController controller) {
  return Builder(
    builder: (context) => TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        isDense: true,
        prefixText: 'p. ',
        hintText: tr(context, 'Page'),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    ),
  );
}

/// One saved note: the quote, page and date, and a ⋮ menu.
class _NoteCard extends StatelessWidget {
  const _NoteCard({
    required this.note,
    required this.onCopy,
    required this.onEdit,
    required this.onDelete,
  });

  final BookNote note;
  final VoidCallback onCopy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = note.createdAt;
    final date =
        '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
    final meta = [if (note.page != null) 'p. ${note.page}', date].join('  ·  ');
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border(
          left: BorderSide(color: theme.colorScheme.primary, width: 4),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  note.body,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontStyle: FontStyle.italic,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (value) {
              if (value == 'copy') {
                onCopy();
              } else if (value == 'edit') {
                onEdit();
              } else {
                onDelete();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'copy', child: Text(tr(context, 'Copy'))),
              PopupMenuItem(value: 'edit', child: Text(tr(context, 'Edit'))),
              PopupMenuItem(
                value: 'delete',
                child: Text(tr(context, 'Delete')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Editing a note in place: change the text or page, then Save.
class _NoteEditor extends StatefulWidget {
  const _NoteEditor({
    required this.note,
    required this.onCancel,
    required this.onSave,
    super.key,
  });

  final BookNote note;
  final VoidCallback onCancel;
  final void Function(String body, int? page) onSave;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _body = TextEditingController(text: widget.note.body);
  late final _page = TextEditingController(
    text: widget.note.page?.toString() ?? '',
  );

  @override
  void dispose() {
    _body.dispose();
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.primary),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _body,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: 500,
            style: const TextStyle(fontStyle: FontStyle.italic),
            decoration: const InputDecoration(border: InputBorder.none),
            onChanged: (_) => setState(() {}),
          ),
          Row(
            children: [
              SizedBox(width: 110, child: _pageField(_page)),
              const Spacer(),
              TextButton(
                onPressed: widget.onCancel,
                child: Text(tr(context, 'Cancel')),
              ),
              const SizedBox(width: 4),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _body.text.trim().isEmpty
                    ? null
                    : () => widget.onSave(
                        _body.text,
                        int.tryParse(_page.text.trim()),
                      ),
                child: Text(tr(context, 'Save')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
