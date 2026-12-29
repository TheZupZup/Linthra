import 'package:flutter/material.dart';

import '../../../app/dimens.dart';
import '../../../core/native/api/webdav.dart';
import '../../../l10n/l10n_context.dart';
import '../source/connection_messages.dart';

/// A folder the user picked: its [path] as the server's listings give it, and
/// its [label] as a person reads it.
typedef WebDavFolderChoice = ({String path, String label});

/// Lets the user walk through the server's folders and pick the one with the
/// music. Null when they leave it as it was.
///
/// [openFolder] says what is in a folder, or throws.
Future<WebDavFolderChoice?> showWebDavFolderPicker(
  BuildContext context, {
  required Future<WebdavAnswer> Function(String folder) openFolder,
}) =>
    showDialog<WebDavFolderChoice>(
      context: context,
      builder: (_) => _WebDavFolderPicker(openFolder: openFolder),
    );

class _WebDavFolderPicker extends StatefulWidget {
  const _WebDavFolderPicker({required this.openFolder});

  final Future<WebdavAnswer> Function(String folder) openFolder;

  @override
  State<_WebDavFolderPicker> createState() => _WebDavFolderPickerState();
}

class _WebDavFolderPickerState extends State<_WebDavFolderPicker> {
  /// The way here from the server's address, whose path is empty.
  final List<String> _way = <String>[''];

  /// What is in the last folder of [_way], null until the server has said.
  WebdavAnswer? _open;
  Object? _error;

  /// Moves with every folder asked for, so an answer that comes after the
  /// user has moved on is dropped.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final int asked = ++_asked;
    setState(() {
      _open = null;
      _error = null;
    });
    try {
      final WebdavAnswer answer = await widget.openFolder(_way.last);
      if (mounted && asked == _asked) setState(() => _open = answer);
    } catch (error) {
      if (mounted && asked == _asked) setState(() => _error = error);
    }
  }

  void _enter(String folder) {
    _way.add(folder);
    _load();
  }

  void _up() {
    _way.removeLast();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final WebdavAnswer? open = _open;
    final Widget title = Text(context.l10n.providerWebDavFolderTitle);
    final Widget folders = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _where(context, open),
        const Divider(),
        Expanded(child: _contents(context, open)),
      ],
    );
    final Widget use = FilledButton(
      onPressed: open == null
          ? null
          : () =>
              Navigator.of(context).pop((path: _way.last, label: open.label)),
      child: Text(context.l10n.providerWebDavUseFolder),
    );
    // A phone has no room to spare around a list of folders.
    if (MediaQuery.sizeOf(context).shortestSide < 600) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(leading: const CloseButton(), title: title),
          body: folders,
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.all(AppSpacing.md),
            child: use,
          ),
        ),
      );
    }
    return AlertDialog(
      title: title,
      content: SizedBox(width: 420, height: 360, child: folders),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        use,
      ],
    );
  }

  Widget _where(BuildContext context, WebdavAnswer? open) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        IconButton(
          tooltip: context.l10n.providerWebDavFolderUp,
          onPressed: _way.length > 1 ? _up : null,
          icon: const Icon(Icons.arrow_upward),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: open == null
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      open.label.isEmpty
                          ? context.l10n.providerWebDavEverything
                          : open.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      context.l10n.providerWebDavSongsHere(open.songs.length),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _contents(BuildContext context, WebdavAnswer? open) {
    final Object? error = _error;
    if (error != null) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                webDavErrorMessage(context.l10n, error),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.md),
              OutlinedButton(
                onPressed: _load,
                child: Text(context.l10n.commonTryAgain),
              ),
            ],
          ),
        ),
      );
    }
    if (open == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (open.folders.isEmpty) {
      return Center(child: Text(context.l10n.providerWebDavNoFolders));
    }
    return ListView.builder(
      itemCount: open.folders.length,
      itemBuilder: (BuildContext context, int index) {
        final WebdavFolder folder = open.folders[index];
        return ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: Text(
            folder.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _enter(folder.path),
        );
      },
    );
  }
}
