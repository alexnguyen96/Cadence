import '../core/models.dart';

/// Sample data for trying the app without an account.
Json demoSeed(DateTime now) {
  final today = dateOnly(now);
  final items = <String, dynamic>{};
  final overlay = <String, dynamic>{};
  var n = 0;

  String at(int day, [int? hour, int minute = 0]) {
    final d = addDays(today, day);
    return hour == null
        ? isoDate(d)
        : isoDateTime(DateTime(d.year, d.month, d.day, hour, minute));
  }

  String task(
    String content, {
    String project = 'inbox',
    String? section,
    String? parent,
    int priority = 4,
    String? date,
    String? repeat,
    int? minutes,
    int? deadline,
    List<String> labels = const [],
    String description = '',
    Json? local,
  }) {
    final id = 'd${++n}';
    items[id] = {
      'id': id,
      'content': content,
      'description': description,
      'project_id': project,
      'section_id': section,
      'parent_id': parent,
      'labels': labels,
      'priority': 5 - priority,
      'child_order': n,
      'checked': false,
      'added_at': now.toUtc().toIso8601String(),
      if (date != null)
        'due': {
          'date': date,
          'string': repeat ?? date,
          'lang': 'en',
          'is_recurring': repeat != null,
        },
      if (minutes != null) 'duration': {'amount': minutes, 'unit': 'minute'},
      if (deadline != null) 'deadline': {'date': at(deadline)},
    };
    if (local != null) overlay[id] = local;
    return id;
  }

  final report = task(
    'Finish the quarterly report',
    project: 'work',
    section: 'writing',
    priority: 1,
    date: at(0, 9),
    minutes: 90,
    deadline: 2,
    labels: ['focus'],
    description: 'Numbers are in the shared folder. Keep it to four pages.',
    local: {'estimate': 4, 'focus_count': 2, 'focus_seconds': 3000},
  );
  task(
    'Collect the sales figures',
    project: 'work',
    section: 'writing',
    parent: report,
  );
  task(
    'Draft the summary',
    project: 'work',
    section: 'writing',
    parent: report,
  );
  task(
    'Design review',
    project: 'work',
    section: 'meetings',
    priority: 2,
    date: at(0, 13),
    minutes: 60,
  );
  task(
    'Reply to the landlord',
    project: 'home',
    priority: 3,
    date: at(0),
    labels: ['5min'],
  );
  task(
    'Water the plants',
    project: 'home',
    date: at(0),
    repeat: 'every 3 days',
    labels: ['5min'],
  );
  task(
    'Evening run',
    project: 'health',
    date: at(0, 18, 30),
    minutes: 45,
    repeat: 'every mon, wed, fri at 18:30',
  );
  task(
    'Renew the passport',
    project: 'home',
    priority: 1,
    date: at(-1),
    deadline: 9,
  );
  task(
    'Plan the sprint',
    project: 'work',
    section: 'meetings',
    priority: 2,
    date: at(1, 10),
    minutes: 60,
    repeat: 'every week at 10:00',
    local: {'estimate': 2},
  );
  task(
    'Book flights to Lisbon',
    project: 'lisbon',
    priority: 2,
    date: at(2),
    deadline: 4,
  );
  task('Find a place to stay', project: 'lisbon', date: at(3));
  task('Dinner with Mara', date: at(2, 19), minutes: 120);
  task(
    'Write chapter two',
    project: 'work',
    section: 'writing',
    priority: 3,
    date: at(3, 9, 30),
    minutes: 120,
    labels: ['focus'],
    local: {'estimate': 5, 'status': 'doing'},
  );
  task('Dentist', project: 'health', date: at(5, 15), minutes: 30, priority: 2);
  task('Read "Deep Work"', project: 'health', labels: ['later']);
  task('Sort the photo archive', project: 'home', labels: ['later']);
  task('Ideas for the garden');
  task(
    'Pay the electricity bill',
    project: 'home',
    date: at(6),
    repeat: 'every month',
    priority: 2,
  );

  Json project(
    String id,
    String name,
    String color,
    int order, {
    bool favorite = false,
    String view = 'list',
  }) => {
    'id': id,
    'name': name,
    'color': color,
    'child_order': order,
    'is_favorite': favorite,
    'view_style': view,
  };

  final sessions = <Json>[];
  void focused(int day, int hour, int minutes, String title, String project) {
    final d = addDays(today, -day);
    sessions.add({
      'id': 's${sessions.length}',
      'title': title,
      'project': project,
      'start': DateTime(d.year, d.month, d.day, hour).toUtc().toIso8601String(),
      'seconds': minutes * 60,
      'completed': true,
      'distractions': day.isEven ? 1 : 0,
    });
  }

  for (final (day, hour, minutes, title, project) in const [
    (0, 7, 25, 'Finish the quarterly report', 'work'),
    (0, 8, 25, 'Finish the quarterly report', 'work'),
    (1, 9, 50, 'Write chapter one', 'work'),
    (1, 14, 25, 'Email', 'inbox'),
    (2, 9, 50, 'Write chapter one', 'work'),
    (2, 10, 50, 'Write chapter one', 'work'),
    (3, 16, 25, 'Tax papers', 'home'),
    (4, 9, 50, 'Design review notes', 'work'),
    (4, 11, 25, 'Lisbon research', 'lisbon'),
    (5, 9, 25, 'Email', 'inbox'),
    (6, 10, 50, 'Write chapter one', 'work'),
  ]) {
    focused(day, hour, minutes, title, project);
  }

  final completed = <String, dynamic>{
    for (final (i, (content, project, day)) in const [
      ('Send the invoice', 'work', 0),
      ('Buy coffee', 'home', 0),
      ('Call the bank', 'home', 1),
      ('Write chapter one', 'work', 1),
      ('Back up the laptop', 'home', 2),
      ('Morning stretch', 'health', 2),
      ('Update the roadmap', 'work', 3),
      ('Order running shoes', 'health', 4),
    ].indexed)
      'c$i': {
        'id': 'c$i',
        'content': content,
        'project_id': project,
        'priority': 1,
        'labels': <String>[],
        'checked': true,
        'completed_at': now
            .subtract(Duration(days: day, minutes: 20 * (i + 1)))
            .toUtc()
            .toIso8601String(),
      },
  };

  return {
    'user': {
      'id': 'demo',
      'full_name': 'Sample data',
      'inbox_project_id': 'inbox',
      'start_day': 1,
      'daily_goal': 5,
      'weekly_goal': 25,
      'karma': 5400,
    },
    'projects': {
      'inbox': {'id': 'inbox', 'name': 'Inbox', 'inbox_project': true},
      'work': project('work', 'Work', 'blue', 1, favorite: true),
      'home': project('home', 'Home', 'orange', 2),
      'health': project('health', 'Health', 'green', 3),
      'lisbon': project(
        'lisbon',
        'Trip to Lisbon',
        'berry_red',
        4,
        view: 'board',
      ),
    },
    'sections': {
      'writing': {
        'id': 'writing',
        'project_id': 'work',
        'name': 'Writing',
        'section_order': 1,
      },
      'meetings': {
        'id': 'meetings',
        'project_id': 'work',
        'name': 'Meetings',
        'section_order': 2,
      },
    },
    'labels': {
      for (final (i, (name, color)) in const [
        ('focus', 'violet'),
        ('5min', 'teal'),
        ('later', 'grey'),
      ].indexed)
        'l$i': {'id': 'l$i', 'name': name, 'color': color, 'item_order': i},
    },
    'filters': {
      'f1': {
        'id': 'f1',
        'name': 'Priority this week',
        'query': '(p1 | p2) & 7 days',
        'color': 'red',
        'item_order': 1,
        'is_favorite': true,
      },
      'f2': {
        'id': 'f2',
        'name': 'Quick wins',
        'query': '@5min | no date & p4',
        'color': 'teal',
        'item_order': 2,
      },
    },
    'items': items,
    'overlay': overlay,
    'completed': completed,
    'modules': {
      'focus': {'sessions': sessions},
      'habits': {
        'list': [
          {
            'id': 'h1',
            'name': 'Read for 20 minutes',
            'icon': '📚',
            'checks': {for (var i = 1; i < 9; i++) at(-i): 1},
          },
          {
            'id': 'h2',
            'name': 'Glasses of water',
            'icon': '💧',
            'target': 6,
            'checks': {at(0): 3, at(-1): 6, at(-2): 6},
          },
          {
            'id': 'h3',
            'name': 'Gym',
            'icon': '🏋️',
            'days': [1, 3, 5],
            'checks': {for (var i = 1; i < 12; i++) at(-i): 1},
          },
        ],
      },
    },
  };
}
