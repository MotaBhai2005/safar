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
