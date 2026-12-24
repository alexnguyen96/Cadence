part of 'store.dart';

enum GroupBy { none, date, priority, label, project, section, assignee }

enum SortBy { manual, date, priority, name, added, deadline }

/// How a list is shown. Stored on the device for every view.
class ViewOptions {
  const ViewOptions({
    this.layout = 'list',
    this.group = GroupBy.none,
    this.sort = SortBy.manual,
    this.descending = false,
    this.showCompleted = false,
    this.foldCompleted = false,
    this.priority,
    this.label,
  });

  final String layout;
  final GroupBy group;
  final SortBy sort;
  final bool descending;
  final bool showCompleted;

  /// Only the heading of the completed tasks is shown.
  final bool foldCompleted;
  final int? priority;
  final String? label;

  bool get isDefault =>
      group == GroupBy.none &&
      sort == SortBy.manual &&
      priority == null &&
      label == null &&
      !showCompleted;

  ViewOptions copyWith({
    String? layout,
    GroupBy? group,
    SortBy? sort,
    bool? descending,
    bool? showCompleted,
    bool? foldCompleted,
    int? Function()? priority,
    String? Function()? label,
  }) => ViewOptions(
    layout: layout ?? this.layout,
    group: group ?? this.group,
    sort: sort ?? this.sort,
    descending: descending ?? this.descending,
    showCompleted: showCompleted ?? this.showCompleted,
    foldCompleted: foldCompleted ?? this.foldCompleted,
    priority: priority == null ? this.priority : priority(),
    label: label == null ? this.label : label(),
  );

  Json toJson() => {
    'layout': layout,
    'group': group.name,
    'sort': sort.name,
    'descending': descending,
    'completed': showCompleted,
    if (foldCompleted) 'completed_folded': true,
    'priority': priority,
    'label': label,
  };

  static ViewOptions fromJson(Json j) => ViewOptions(
    layout: j['layout'] as String? ?? 'list',
    group: GroupBy.values.asNameMap()[j['group']] ?? GroupBy.none,
    sort: SortBy.values.asNameMap()[j['sort']] ?? SortBy.manual,
    descending: j['descending'] == true,
    showCompleted: j['completed'] == true,
    foldCompleted: j['completed_folded'] == true,
    priority: (j['priority'] as num?)?.toInt(),
    label: j['label'] as String?,
  );
}

typedef TaskGroup = ({String title, String? id, List<Task> tasks});

extension StoreQueries on AppStore {
  DateParser get dates => DateParser(
    now: clock(),
    dayFirst: setting<bool>('day_first') ?? user['date_format'] == 0,
    nextWeekDay: (user['next_week'] as num?)?.toInt() ?? DateTime.monday,
    weekendDay:
        (user['weekend_start_day'] as num?)?.toInt() ?? DateTime.saturday,
  );

  /// 1 is Monday and 7 is Sunday.
  int get weekStart =>
      (setting<num>('week_start') ?? user['start_day'] as num?)?.toInt() ?? 1;

  DateTime get today => dateOnly(clock());

  Map<String, Task> get _tasks => _memo(
    'tasks',
    () => {
      for (final e in _map('items').entries)
        e.key: Task(e.value as Json, (_overlay[e.key] as Json?) ?? const {}),
    },
  );

  Iterable<Task> get tasks => _tasks.values;
  Task? task(String id) => _tasks[resolve(id)];

  List<Project> get projects => _memo('projects', () {
    final all = [for (final p in _map('projects').values) Project(p as Json)]
      ..removeWhere((p) => p.isArchived)
      ..sort(
        (a, b) => a.isInbox != b.isInbox
            ? (a.isInbox ? -1 : 1)
            : compareOrder(a.orderKey, b.orderKey, a.order, b.order),
      );
    return all;
  });
  List<Project> get archivedProjects => [
    for (final p in _map('projects').values)
      if (Project(p as Json).isArchived) Project(p),
  ];
  Map<String, Project> get projectsById =>
      _memo('projectsById', () => {for (final p in projects) p.id: p});
  Project? project(String? id) => id == null ? null : projectsById[resolve(id)];

  /// Projects in display order with their nesting depth.
  List<({Project project, int depth})> get projectTree =>
      _memo('projectTree', () {
        final out = <({Project project, int depth})>[];
        void visit(String? parent, int depth) {
          for (final p in projects) {
            if (p.isInbox || p.parentId != parent) continue;
            out.add((project: p, depth: depth));
            if (depth < 8) visit(p.id, depth + 1);
          }
        }

        visit(null, 0);
        // A child whose parent is archived or missing must still be reachable.
        final seen = {for (final e in out) e.project.id};
        for (final p in projects) {
          if (!p.isInbox && !seen.contains(p.id)) {
            out.add((project: p, depth: 0));
          }
        }
        return out;
      });

  /// [projectTree] without what is inside folded projects.
  List<({Project project, int depth, bool isParent})> get openProjectTree {
    final tree = projectTree;
    final out = <({Project project, int depth, bool isParent})>[];
    var folded = 99;
    for (final (i, (:project, :depth)) in tree.indexed) {
      if (depth > folded) continue;
      final isParent = i + 1 < tree.length && tree[i + 1].depth > depth;
      out.add((project: project, depth: depth, isParent: isParent));
      folded = project.isCollapsed ? depth : 99;
    }
    return out;
  }

  List<Section> get _sections => _memo(
    'sections',
    () => [for (final s in _map('sections').values) Section(s as Json)]
      ..removeWhere((s) => s.isArchived)
      ..sort((a, b) => a.order.compareTo(b.order)),
  );
  Map<String, Section> get sectionsById =>
      _memo('sectionsById', () => {for (final s in _sections) s.id: s});
  List<Section> get allSections => _sections;
  List<Section> sectionsOf(String projectId) {
    final id = resolve(projectId);
    return _sections.where((s) => s.projectId == id).toList();
  }

  List<Label> get labels => _memo(
    'labels',
    () => [for (final l in _map('labels').values) Label(l as Json)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  /// Label names including shared ones that only exist on tasks.
  List<String> get labelNames => _memo('labelNames', () {
    final names = {
      for (final l in labels) l.name,
      for (final t in tasks) ...t.labels,
    };
    return names.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  });

  List<SavedFilter> get filters => _memo(
    'filters',
    () =>
        [for (final f in _map('filters').values) SavedFilter(f as Json)]
          ..sort((a, b) => a.order.compareTo(b.order)),
  );

  List<Reminder> get reminders => _memo(
    'reminders',
    () => [for (final r in _map('reminders').values) Reminder(r as Json)],
  );
  List<Reminder> remindersOf(String taskId) {
    final id = resolve(taskId);
    return reminders.where((r) => r.taskId == id).toList();
  }

  List<Comment> commentsOf({String? taskId, String? projectId}) {
    final notes = taskId != null ? 'notes' : 'project_notes';
    final id = resolve(taskId ?? projectId!);
    return [
      for (final n in _map(notes).values)
        if ((n as Json)[taskId != null ? 'item_id' : 'project_id'] == id)
          Comment(n),
    ]..sort((a, b) => a.postedAt.compareTo(b.postedAt));
  }

  Map<String, int> get commentCounts => _memo('commentCounts', () {
    final out = <String, int>{};
    for (final n in _map('notes').values) {
      final id = (n as Json)['item_id'] as String?;
      if (id != null) out[id] = (out[id] ?? 0) + 1;
    }
    return out;
  });

  /// Name to id, for "+Name" and "assigned to:".
  Map<String, String> get people => {
    for (final c in _map('collaborators').values)
      '${(c as Json)['full_name'] ?? c['email']}': '${c['id']}',
  };
  String personName(String? id) =>
      ((_map('collaborators')[id] as Json?)?['full_name'] as String?) ??
      (id == '${user['id']}' ? 'You' : 'Someone');

  // ----------------------------------------------------------------- lists

  static int compareManual(Task a, Task b) =>
      compareOrder(a.orderKey, b.orderKey, a.childOrder, b.childOrder);

  /// By order key, then what has none yet, because it is new, by its number.
  static int compareOrder(String keyA, String keyB, int a, int b) {
    if (keyA.isEmpty != keyB.isEmpty) return keyA.isEmpty ? 1 : -1;
    final c = keyA.compareTo(keyB);
    return c != 0 ? c : a.compareTo(b);
  }

  Map<String?, List<Task>> get _children => _memo('children', () {
    final out = <String?, List<Task>>{};
    for (final t in tasks) {
      (out[t.parentId] ??= []).add(t);
    }
    for (final list in out.values) {
      list.sort(compareManual);
    }
    return out;
  });
  List<Task> childrenOf(String id) => _children[resolve(id)] ?? const [];

  int depthOf(String id) {
    var depth = 0;
    for (var t = task(id); t?.parentId != null && depth < 9; depth++) {
      t = task(t!.parentId!);
    }
    return depth;
  }

  /// [ids] without the sub-tasks of others among them, which go along anyway.
  List<String> topmost(Iterable<String> ids) {
    final all = {for (final id in ids) resolve(id)};
    bool isInside(String id) {
      final parent = task(id)?.parentId;
      return parent != null && (all.contains(parent) || isInside(parent));
    }

    return all.where((id) => !isInside(id)).toList();
  }

  /// Completed and total direct sub-tasks.
  ({int done, int total}) progressOf(String id) {
    final open = childrenOf(id).length;
    final done = _map('completed').values
        .where((t) => (t as Json)['parent_id'] == resolve(id))
        .length;
    return (done: done, total: open + done);
  }

  /// Top-level tasks of a project; a nested task whose parent sits elsewhere
  /// counts as top level.
  List<Task> projectTasks(String projectId) {
    final id = resolve(projectId);
    return tasks
        .where(
          (t) =>
              t.projectId == id &&
              (t.parentId == null || task(t.parentId!)?.projectId != id),
        )
        .toList()
      ..sort(compareManual);
  }

  int openCount(String projectId) =>
      _memo('openCounts', () {
        final out = <String, int>{};
        for (final t in tasks) {
          if (t.isUncompletable) continue;
          out[t.projectId ?? ''] = (out[t.projectId ?? ''] ?? 0) + 1;
        }
        return out;
      })[resolve(projectId)] ??
      0;

  Map<DateTime, List<Task>> get tasksByDay => _memo('byDay', () {
    final out = <DateTime, List<Task>>{};
    for (final t in tasks) {
      final day = t.due?.day;
      if (day != null) (out[day] ??= []).add(t);
    }
    for (final list in out.values) {
      list.sort(compareDay);
    }
    return out;
  });

  int compareDay(Task a, Task b) {
    final keys = _map('day_keys');
    final ka = keys[a.id] as String?;
    final kb = keys[b.id] as String?;
    if (ka != null && kb != null && ka != kb) return ka.compareTo(kb);
    final ta = a.due?.hasTime == true;
    final tb = b.due?.hasTime == true;
    if (ta && tb) {
      final c = a.due!.date.compareTo(b.due!.date);
      if (c != 0) return c;
    } else if (ta != tb) {
      return ta ? -1 : 1;
    }
    if (a.priority != b.priority) return a.priority.compareTo(b.priority);
    return compareManual(a, b);
  }

  List<Task> tasksOn(DateTime day) => tasksByDay[dateOnly(day)] ?? const [];

  List<Task> get overdueTasks => _memo('overdue', () {
    final t0 = today;
    return tasks.where((t) => t.due != null && t.due!.day.isBefore(t0)).toList()
      ..sort((a, b) => a.due!.date.compareTo(b.due!.date));
  });

  /// Days a repeating task will fall on later, drawn lightly on the calendar.
  Map<DateTime, List<Task>> projectedRepeats(DateTime from, DateTime to) =>
      _memo('repeats${isoDate(from)}${isoDate(to)}', () {
        final out = <DateTime, List<Task>>{};
        final parser = dates;
        for (final t in tasks) {
          final due = t.due;
          if (due == null || !due.isRecurring) continue;
          final rule = parser.parseExact(due.string)?.recurrence;
          if (rule == null) continue;
          for (final at in rule.occurrences(due.date, to)) {
            if (!at.isBefore(from)) (out[dateOnly(at)] ??= []).add(t);
          }
        }
        return out;
      });

  List<Task> search(String text) {
    final words = text.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return const [];
    return tasks.where((t) {
      final haystack = [
        t.content,
        t.description,
        ...t.labels,
        project(t.projectId)?.name ?? '',
      ].join(' ').toLowerCase();
      return words.every(haystack.contains);
    }).toList();
  }

  FilterContext get _filterContext => FilterContext(
    now: clock(),
    dates: dates,
    projects: projectsById,
    sections: sectionsById,
    userId: '${user['id']}',
    people: {
      for (final c in _map('collaborators').values) ...{
        '${(c as Json)['full_name']}'.toLowerCase(): '${c['id']}',
        '${c['email']}'.toLowerCase(): '${c['id']}',
      },
    },
  );

  /// Throws [FormatException] for a query that cannot be read.
  List<TaskGroup> runFilter(String query) {
    final parsed = FilterQuery.parse(query, _filterContext);
    return [
      for (final part in parsed.parts)
        (
          title: part.title,
          id: null,
          tasks: tasks.where(part.test).toList()..sort(compareDay),
        ),
    ];
  }

  // ----------------------------------------------------------- view options

  ViewOptions viewOptions(String view) {
    final raw = (_map('settings')['views'] as Map?)?[resolve(view)];
    if (raw is Json) return ViewOptions.fromJson(raw);
    final style = project(view)?.viewStyle;
    return ViewOptions(layout: style ?? 'list');
  }

  void setViewOptions(String view, ViewOptions options) {
    final views = (_map('settings')['views'] ??= <String, dynamic>{}) as Map;
    views[resolve(view)] = options.toJson();
    final p = project(view);
    // Todoist only stores the calendar layout on paid plans.
    if (p != null &&
        p.viewStyle != options.layout &&
        (options.layout != 'calendar' || can('calendar_layout'))) {
      updateProject(p.id, {'view_style': options.layout});
    } else {
      _changed();
    }
  }

  List<Task> arrange(Iterable<Task> source, ViewOptions o) {
    final list = source
        .where(
          (t) =>
              (o.priority == null || t.priority == o.priority) &&
              (o.label == null || t.labels.contains(o.label)),
        )
        .toList();
    if (o.sort == SortBy.manual) return list;
    final far = DateTime(9999);
    int compare(Task a, Task b) => switch (o.sort) {
      SortBy.date => (a.due?.date ?? far).compareTo(b.due?.date ?? far),
      SortBy.deadline => (a.deadline ?? far).compareTo(b.deadline ?? far),
      SortBy.priority => a.priority.compareTo(b.priority),
      SortBy.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      SortBy.added => (a.addedAt ?? far).compareTo(b.addedAt ?? far),
      SortBy.manual => 0,
    };
    list.sort((a, b) {
      final c = compare(a, b);
      return c == 0
          ? compareManual(a, b)
          : o.descending
          ? -c
          : c;
    });
    return list;
  }

  List<TaskGroup> group(List<Task> source, GroupBy by) {
    if (by == GroupBy.none) return [(title: '', id: null, tasks: source)];
    final groups = <String, ({String title, List<Task> tasks, String sort})>{};
    void put(String key, String title, String sort, Task t) =>
        (groups[key] ??= (title: title, tasks: [], sort: sort)).tasks.add(t);
    for (final t in source) {
      switch (by) {
        case GroupBy.date:
          final d = t.due?.day;
          if (d == null) {
            put('none', 'No date', '~', t);
          } else if (d.isBefore(today)) {
            put('overdue', 'Overdue', '0', t);
          } else {
            put(isoDate(d), StoreCommands._short(d), isoDate(d), t);
          }
        case GroupBy.priority:
          put('${t.priority}', 'Priority ${t.priority}', '${t.priority}', t);
        case GroupBy.label:
          if (t.labels.isEmpty) put('none', 'No label', '~', t);
          for (final l in t.labels) {
            put(l, '@$l', l.toLowerCase(), t);
          }
        case GroupBy.project:
          final p = project(t.projectId);
          put(
            t.projectId ?? '',
            p?.name ?? 'Inbox',
            '${p?.order ?? 0}'.padLeft(8, '0'),
            t,
          );
        case GroupBy.section:
          final s = sectionsById[t.sectionId];
          put(
            t.sectionId ?? '',
            s?.name ?? 'No section',
            s == null ? '' : '${s.order}'.padLeft(8, '0'),
            t,
          );
        case GroupBy.assignee:
          put(
            t.responsibleUid ?? '',
            t.responsibleUid == null
                ? 'Unassigned'
                : personName(t.responsibleUid),
            t.responsibleUid == null ? '~' : personName(t.responsibleUid),
            t,
          );
        case GroupBy.none:
          break;
      }
    }
    final sorted = groups.entries.toList()
      ..sort((a, b) => a.value.sort.compareTo(b.value.sort));
    return [
      for (final e in sorted)
        (title: e.value.title, id: e.key, tasks: e.value.tasks),
    ];
  }

  // ------------------------------------------------------------- completed

  List<Task> get recentlyCompleted => _memo(
    'completedList',
    () => [for (final t in _map('completed').values) Task(t as Json)]
      ..sort(
        (a, b) => (b.completedAt ?? DateTime(0)).compareTo(
          a.completedAt ?? DateTime(0),
        ),
      ),
  );

  /// Tasks finished on [day], from Todoist's stats plus unsent completions.
  int completedOn(DateTime day) {
    final key = isoDate(day);
    final days = stats['days_items'] as List? ?? const [];
    var remote = 0;
    for (final raw in days) {
      if ((raw as Map)['date'] == key) {
        remote = (raw['total_completed'] as num?)?.toInt() ?? 0;
      }
    }
    if (isDemo) {
      return recentlyCompleted
          .where((t) => t.completedAt != null && isoDate(t.completedAt!) == key)
          .length;
    }
    final waiting = _queue.where((c) {
      if (c['type'] != 'item_close') return false;
      final at = DateTime.tryParse('${(c['fx'] as Json?)?['completed_at']}')
          ?.toLocal();
      return at != null && isoDate(at) == key;
    }).length;
    return remote + waiting;
  }

  int get dailyGoal => (user['daily_goal'] as num?)?.toInt() ?? 5;
  int get weeklyGoal => (user['weekly_goal'] as num?)?.toInt() ?? 30;

  /// Whether a task that is no longer open was finished, not deleted.
  bool isCompleted(String id) => _map('completed').containsKey(resolve(id));

  /// Merges a page of completed history fetched from Todoist.
  void rememberCompleted(Iterable<Json> items) {
    for (final item in items) {
      final task = {...item, 'checked': true};
      _openEntity('items', task);
      _rememberCompleted(task);
    }
    _changed();
  }
}
