import 'package:flutter/material.dart';

// Read the current template, not a fixed mapping of forum IDs to fields.
const readThreadOptionsJs = r'''
  const sorts = [];
  for (const a of document.querySelectorAll('ul.tb a[onclick*="switchpost"]')) {
    const match = a.getAttribute('onclick').match(/switchpost\('([^']+)'\)/);
    if (!match) continue;
    const url = new URL(match[1], location.href);
    if (url.searchParams.get('action') !== 'newthread') continue;
    const special = url.searchParams.get('special');
    const id = special || url.searchParams.get('sortid') || '';
    if (/^\d*$/.test(id)) sorts.push([special ? 'special:' + id : id, a.textContent.trim()]);
  }
  info.sorts = sorts;
  const note = Array.from(form.querySelectorAll('th')).find(th => th.textContent.trim() === '发帖说明');
  info.postNote = note?.nextElementSibling?.textContent.trim() || '';
  const groups = new Map();
  for (const el of form.elements) {
    if (el.disabled || !/^typeoption\[\w+\](?:\[\])?$/.test(el.name)) continue;
    if (!['radio', 'checkbox', 'text', 'url', 'date', 'textarea'].includes(el.type)) continue;
    const row = el.closest('tr');
    const heading = row?.querySelector('th');
    if (!groups.has(el.name)) groups.set(el.name, {
      name: el.name, kind: el.type, label: (heading?.textContent || el.name).replace(/^\s*\*/, '').trim(),
      required: el.required || !!heading?.querySelector('.rq'),
      help: (row?.querySelector('td .d')?.textContent || '').replace(/<br\s*\/?>/gi, '\n').trim(),
      choices: {}, values: []
    });
    const g = groups.get(el.name);
    if (el.type === 'radio' || el.type === 'checkbox') {
      g.choices[el.value] = (el.closest('label')?.textContent || el.value).trim();
      if (el.checked) g.values.push(el.value);
    } else {
      g.values = [el.value];
    }
  }
  const tags = form.elements.namedItem('tags');
  if (tags && !tags.disabled) {
    const table = tags.closest('table');
    const recent = {};
    for (const a of table?.querySelectorAll('p.mtn a') || []) {
      const label = a.textContent.trim();
      if (label) recent[label] = label;
    }
    groups.set('tags', {name:'tags', kind:'tags', label:'主题标签', required:tags.required,
      help:table?.querySelector('p:not(.mtn)')?.textContent.trim() || '',
      choices:recent, values:[tags.value]});
  }
  info.postFields = Array.from(groups.values());
  ''';

// FormData is a multimap: append each checked checkbox under its original [] name.
const appendThreadOptionsJs = r'''
  const form = document.getElementById('postform');
  if (!form || (form.elements.namedItem('sortid')?.value || '') !== (formData.get('sortid') || ''))
    throw new Error('发帖模板已变化，请重新选择');
  for (const el of form.elements) {
    if (el.disabled || !el.name?.startsWith('typeoption[') ||
        !Object.prototype.hasOwnProperty.call(postValues, el.name)) continue;
    const values = postValues[el.name];
    if (el.type === 'radio' || el.type === 'checkbox') {
      el.checked = values.includes(el.value);
      if (!el.checked) continue;
    } else {
      el.value = values[0] || '';
    }
    formData.append(el.name, el.value);
  }
  const tags = form.elements.namedItem('tags');
  if (tags && postValues.tags) {
    tags.value = postValues.tags[0] || '';
    form.elements.namedItem('subject').value = formData.get('subject');
    // The forum adds selected class labels (and event tags) to the manual tags.
    if (typeof updateTagStringByClass === 'function') updateTagStringByClass(true);
    formData.set('tags', tags.value);
    tags.value = postValues.tags[0] || '';
  }
  ''';

class ThreadPostField {
  ThreadPostField.fromJson(Map json)
    : name = json['name'],
      kind = json['kind'],
      label = json['label'],
      required = json['required'] == true,
      help = json['help'] ?? '',
      choices = Map<String, String>.from(json['choices']),
      values = List<String>.from(json['values']);

  final String name, kind, label, help;
  final bool required;
  final Map<String, String> choices;
  List<String> values;

  bool get isChoice => kind == 'checkbox' || kind == 'radio';
  String get text => values.firstOrNull ?? '';
  List<String> get tags => text
      .split(RegExp(r'[,，\s]+'))
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();

  int? get maxCount {
    final match =
        (kind == 'tags'
                ? RegExp(r'最多可填写\s*(\d+)')
                : RegExp(r'选\s*\d+\s*至\s*(\d+)\s*项'))
            .firstMatch(help);
    return match == null ? null : int.tryParse(match[1]!);
  }

  String? get error {
    if (required && (isChoice ? values.isEmpty : text.trim().isEmpty)) {
      return isChoice ? '请选择：$label' : '请填写：$label';
    }
    final limit = maxCount;
    if (limit != null &&
        (kind == 'tags' ? tags.length : values.length) > limit) {
      return '$label最多可选 $limit 项';
    }
    return null;
  }

  void retainFrom(ThreadPostField? old) {
    if (old == null || old.kind != kind) return;
    values = isChoice
        ? old.values.where(choices.containsKey).toList()
        : List.of(old.values);
  }

  List<String> get submissionValues =>
      kind == 'tags' ? [tags.join(',')] : values;
}

class ThreadOptionsSheet extends StatelessWidget {
  const ThreadOptionsSheet({
    super.key,
    required this.fields,
    this.note = '',
    this.validationError,
  });
  final List<ThreadPostField> fields;
  final String note;
  final String? validationError;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.85,
        child: Column(
          children: [
            ListTile(
              title: const Text('主题标签与发帖信息'),
              subtitle: validationError == null
                  ? null
                  : Text(
                      validationError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
              trailing: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成'),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: fields.length + (note.isEmpty ? 0 : 1),
                separatorBuilder: (_, _) => const Divider(height: 24),
                itemBuilder: (_, i) {
                  if (note.isNotEmpty && i == 0) return Text('发帖说明：$note');
                  final field = fields[i - (note.isEmpty ? 0 : 1)];
                  return _FieldEditor(key: ValueKey(field.name), field: field);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldEditor extends StatefulWidget {
  const _FieldEditor({super.key, required this.field});
  final ThreadPostField field;
  @override
  State<_FieldEditor> createState() => _FieldEditorState();
}

class _FieldEditorState extends State<_FieldEditor> {
  late final controller = TextEditingController(text: widget.field.text);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Widget _buildChoiceChip(ThreadPostField f, MapEntry<String, String> option) {
    final scheme = Theme.of(context).colorScheme;
    final selected = (f.kind == 'tags' ? f.tags : f.values).contains(
      option.key,
    );
    final labelStyle = TextStyle(
      color: selected ? scheme.onPrimary : scheme.onSurface,
      fontSize: 13,
      fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
    );
    return FilterChip(
      label: Text(option.value, style: labelStyle),
      selected: selected,
      labelStyle: labelStyle,
      backgroundColor: scheme.primary.withOpacity(0.08),
      selectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      side: BorderSide(
        color: selected ? scheme.primary : scheme.outlineVariant,
      ),
      onSelected: (on) {
        final values = f.kind == 'tags' ? f.tags : List.of(f.values);
        if (f.kind == 'radio') values.clear();
        if (on) {
          if (f.maxCount != null && values.length >= f.maxCount!) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('${f.label}最多可选 ${f.maxCount} 项')),
            );
            return;
          }
          values.add(option.key);
        } else {
          values.remove(option.key);
        }
        setState(() {
          f.values = f.kind == 'tags' ? [values.join(',')] : values;
          if (f.kind == 'tags') controller.text = f.text;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${f.label}${f.required ? '（必填）' : ''}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (f.help.isNotEmpty)
          Text(f.help, style: Theme.of(context).textTheme.bodySmall),
        if (!f.isChoice)
          TextField(
            controller: controller,
            minLines: 1,
            maxLines: f.kind == 'textarea' ? 4 : 1,
            onChanged: (s) => setState(() => f.values = [s]),
          ),
        if (f.choices.isNotEmpty)
          Wrap(
            spacing: 6,
            children: [
              for (final option in f.choices.entries)
                _buildChoiceChip(f, option),
            ],
          ),
      ],
    );
  }
}
