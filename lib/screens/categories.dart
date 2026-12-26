import 'package:flutter/material.dart';

import '../data.dart';
import '../money.dart';
import '../theme.dart';

String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Asks for a category name. Returns null when cancelled or left empty.
Future<String?> askCategoryName(BuildContext context, {String initial = '', String action = 'Add category'}) async {
  final name = TextEditingController(text: initial);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(initial.isEmpty ? 'New category' : 'Rename ${_cap(initial)}'),
      content: TextField(
        controller: name,
        autofocus: true,
        maxLength: 24,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Name', hintText: 'For example, puja or gifts'),
        onSubmitted: (_) => Navigator.pop(context, true),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
  final n = categoryName(name.text);
  return ok == true && n.isNotEmpty ? n : null;
}

/// Pick a category (or make a new one) for [label], now in [current]. Returns the chosen
/// name, or null when nothing changed.
Future<String?> pickCategory(BuildContext context, TripStore store, String label, String current) async {
  final picked = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Category for $label', style: numerals(20)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in [...chartCategories, ...store.ownCategories])
              ChoiceChip(
                avatar: Icon(categoryStyle(c).$1, size: 18),
                label: Text(_cap(c)),
                selected: current == c,
                showCheckmark: false,
                onSelected: (_) => Navigator.pop(context, c),
              ),
            ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('New category'),
              onPressed: () => Navigator.pop(context, '+new'),
            ),
          ]),
          if (store.ownCategories.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, '+manage'),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Rename or delete your categories'),
            ),
          ],
        ]),
      ),
    ),
  );
  if (picked == null || !context.mounted) return null;
  if (picked == '+manage') {
    await manageCategories(context, store);
    return null;
  }
  if (picked != '+new') return picked == current ? null : picked;
  final n = await askCategoryName(context);
  if (n == null || !context.mounted) return null;
  try {
    return await store.addCategory(n);
  } catch (e) {
    if (context.mounted) toast(context, failMessage('Category not added', e));
    return null;
  }
}

/// Moves a saved expense to another category.
Future<void> changeCategory(BuildContext context, TripStore store, Json expense) async {
  final name = await pickCategory(context, store, expense['label'], expense['category']);
  if (name == null || name == expense['category'] || !context.mounted) return;
  try {
    await store.setCategory(expense, name);
    if (context.mounted) toast(context, '${expense['label']} moved to ${_cap(name)}.');
  } catch (e) {
    if (context.mounted) toast(context, failMessage('Category not changed', e));
  }
}

/// Rename or delete the categories you made. Renaming moves every expense in it, on every trip.
Future<void> manageCategories(BuildContext context, TripStore store) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 8, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your categories', style: numerals(20)),
              const Text('Changes apply to every trip.', style: TextStyle(color: C.muted)),
              const SizedBox(height: 8),
              if (store.ownCategories.isEmpty) const Text('None left.'),
              for (final c in store.ownCategories)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(categoryStyle(c).$1),
                  title: Text(_cap(c)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Rename ${_cap(c)}',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final n = await askCategoryName(context, initial: c, action: 'Rename');
                        if (n == null || n == c) return;
                        try {
                          await store.renameCategory(c, n);
                          set(() {});
                        } catch (e) {
                          if (context.mounted) toast(context, failMessage('Not renamed', e));
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Delete ${_cap(c)}',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final sure = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text('Delete ${_cap(c)}?'),
                            content: const Text('Its expenses move to Other. Nothing is deleted.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(context, true), child: const Text('Delete category')),
                            ],
                          ),
                        );
                        if (sure != true) return;
                        try {
                          await store.deleteCategory(c);
                          set(() {});
                        } catch (e) {
                          if (context.mounted) toast(context, failMessage('Not deleted', e));
                        }
                      },
                    ),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );

/// Categories for every trip, from the main menu: the six built in, and your own to add,
/// rename or delete.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesState();
}

class _CategoriesState extends State<CategoriesScreen> {
  List<String>? own;
  Object? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await fetchCategories();
      if (mounted) {
        setState(() {
          own = list;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _guard(String what, Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (e) {
      if (mounted) toast(context, failMessage(what, e));
    }
  }

  Future<void> _add() async {
    final n = await askCategoryName(context);
    if (n == null || !mounted) return;
    if (chartCategories.contains(n) || (own ?? []).contains(n)) {
      toast(context, '${_cap(n)} is already there.');
      return;
    }
    await _guard('Category not added', () => addOwnCategory(n));
  }

  Future<void> _rename(String c) async {
    final n = await askCategoryName(context, initial: c, action: 'Rename');
    if (n == null || n == c || !mounted) return;
    await _guard('Not renamed', () => renameOwnCategory(c, n));
  }

  Future<void> _delete(String c) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${_cap(c)}?'),
        content: const Text('Its expenses on every trip move to Other. Nothing is deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete category')),
        ],
      ),
    );
    if (sure == true) await _guard('Not deleted', () => deleteOwnCategory(c));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Categories')),
        floatingActionButton: own == null
            ? null
            : FloatingActionButton.extended(
                onPressed: _add, icon: const Icon(Icons.add), label: const Text('New category')),
        body: error != null && own == null
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(failMessage('Categories not loaded', error!), textAlign: TextAlign.center),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ]),
              )
            : own == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                      const Text('These apply to every trip. Chat files expenses into them, and you can '
                          'change any entry\'s category on the Money tab.', style: TextStyle(color: C.muted)),
                      const SizedBox(height: 16),
                      Text('Built in', style: numerals(18)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final c in chartCategories)
                          Chip(avatar: Icon(categoryStyle(c).$1, size: 18), label: Text(_cap(c))),
                      ]),
                      const SizedBox(height: 20),
                      Text('Yours', style: numerals(18)),
                      if (own!.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('None yet. Add one for things you buy often, like puja or gifts.',
                              style: TextStyle(color: C.muted)),
                        ),
                      for (final c in own!)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(categoryStyle(c).$1),
                          title: Text(_cap(c)),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(tooltip: 'Rename ${_cap(c)}', icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _rename(c)),
                            IconButton(tooltip: 'Delete ${_cap(c)}', icon: const Icon(Icons.delete_outline),
                                onPressed: () => _delete(c)),
                          ]),
                        ),
                    ]),
                  ),
      );
}
