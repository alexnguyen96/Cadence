/// Typed views over Todoist's JSON.
///
/// Entities keep the raw server map so fields this app does not know about
/// survive a round trip. Values the current Todoist plan refuses live in a
/// separate `local` map and are merged on read.
library;

typedef Json = Map<String, dynamic>;

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Calendar-day arithmetic that is safe across daylight-saving changes.
DateTime addDays(DateTime d, int days) =>
    DateTime(d.year, d.month, d.day + days, d.hour, d.minute, d.second);

/// Whole calendar days from [a] to [b], ignoring clock changes.
int daysBetween(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String isoDateTime(DateTime d) =>
    '${isoDate(d)}T${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:00';

class Due {
  const Due({
    required this.date,
    required this.hasTime,
    this.string = '',
    this.lang = 'en',
    this.isRecurring = false,
    this.timezone,
  });

  /// Local wall-clock time. Midnight when [hasTime] is false.
  final DateTime date;
  final bool hasTime;
  final String string;
  final String lang;
  final bool isRecurring;
  final String? timezone;

  DateTime get day => dateOnly(date);

  static Due? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['date'];
    if (text is! String || text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    final hasTime = text.length > 10;
    return Due(
      date: hasTime ? parsed.toLocal() : dateOnly(parsed),
      hasTime: hasTime,
      string: raw['string'] as String? ?? '',
      lang: raw['lang'] as String? ?? 'en',
      isRecurring: raw['is_recurring'] == true,
      timezone: raw['timezone'] as String?,
    );
  }

  Json toJson() => {
    // Fixed-timezone dues are stored in UTC, floating ones as wall-clock time.
    'date': !hasTime
        ? isoDate(date)
        : timezone == null
        ? isoDateTime(date)
        : '${isoDateTime(date.toUtc())}Z',
    'string': string,
    'lang': lang,
    'is_recurring': isRecurring,
    'timezone': timezone,
  };

  Due at(DateTime value, {bool? withTime}) => Due(
    date: value,
    hasTime: withTime ?? hasTime,
    string: string,
    lang: lang,
    isRecurring: isRecurring,
    timezone: (withTime ?? hasTime) ? timezone : null,
  );
}

class Task {
  Task(this.raw, [this.local = const {}]);

  final Json raw;
  final Json local;

  String get id => raw['id'] as String;
  String get content => raw['content'] as String? ?? '';
  String get description => raw['description'] as String? ?? '';

  /// Locked with a key this device does not have.
  bool get isShut => raw['_text'] == 'shut';

  /// Todoist marks a task as uncompletable by prefixing it with an asterisk.
  bool get isUncompletable => content.startsWith('* ');
  String get title => isUncompletable ? content.substring(2) : content;

  String? get projectId =>
      local['project_id'] as String? ?? raw['project_id'] as String?;
  String? get sectionId => local.containsKey('section_id')
      ? local['section_id'] as String?
      : local['project_id'] != null
      ? null
      : raw['section_id'] as String?;
  String? get parentId => raw['parent_id'] as String?;
  List<String> get labels =>
      ((raw['labels'] as List?) ?? const []).cast<String>();

  /// 1 (urgent) to 4 (none), as shown in the interface. The API is inverted.
  int get priority => 5 - ((raw['priority'] as num?)?.toInt() ?? 1);

  late final Due? due = Due.fromJson(raw['due']);

  late final DateTime? deadline = () {
    final value = raw['deadline'] ?? local['deadline'];
    final text = value is Map ? value['date'] : value;
    final parsed = text is String ? DateTime.tryParse(text) : null;
    return parsed == null ? null : dateOnly(parsed);
  }();

  int? get durationMinutes {
    final value = raw['duration'] ?? local['duration'];
    if (value is! Map) return null;
    final amount = (value['amount'] as num?)?.toInt();
    if (amount == null || amount <= 0) return null;
    return value['unit'] == 'day' ? amount * 1440 : amount;
  }

  DateTime? get end {
    final d = due;
    if (d == null || !d.hasTime) return null;
    return d.date.add(Duration(minutes: durationMinutes ?? 30));
  }

  bool get checked => raw['checked'] == true;
  bool get isCollapsed => raw['is_collapsed'] == true;
  int get childOrder => (raw['child_order'] as num?)?.toInt() ?? 0;
  String get orderKey => raw['order_key'] as String? ?? '';
  int get dayOrder => (raw['day_order'] as num?)?.toInt() ?? -1;
  String? get responsibleUid => raw['responsible_uid'] as String?;
  String? get addedByUid => raw['added_by_uid'] as String?;
  DateTime? get addedAt =>
      DateTime.tryParse(raw['added_at'] as String? ?? '')?.toLocal();
  DateTime? get completedAt =>
      DateTime.tryParse(raw['completed_at'] as String? ?? '')?.toLocal();
  DateTime? get updatedAt =>
      DateTime.tryParse(raw['updated_at'] as String? ?? '')?.toLocal();
  bool get isLocalOnly => id.startsWith(localPrefix);

  // Pomodoro and planning data. Todoist has no equivalent, so it is always local.
  int? get estimate => (local['estimate'] as num?)?.toInt();
  int get focusSeconds => (local['focus_seconds'] as num?)?.toInt() ?? 0;
  int get focusCount => (local['focus_count'] as num?)?.toInt() ?? 0;
  String get status => local['status'] as String? ?? 'todo';
  List<String> get blockedBy =>
      ((local['blocked_by'] as List?) ?? const []).cast<String>();

  /// Fields that exist only on this device, for the "kept here" hint.
  List<String> get deviceOnlyFields => [
    if (raw['deadline'] == null && local['deadline'] != null) 'deadline',
    if (raw['duration'] == null && local['duration'] != null) 'duration',
    if (local['project_id'] != null) 'project',
  ];

  bool isOverdue(DateTime now) {
    final d = due;
    if (d == null || checked) return false;
    return d.hasTime ? d.date.isBefore(now) : d.day.isBefore(dateOnly(now));
  }
}

/// Entities the plan would not accept. They never reach the command queue.
const localPrefix = 'local-';
bool isLocalId(String? id) => id != null && id.startsWith(localPrefix);

/// Whether an entry was made on this device and Todoist has not named it yet.
bool isOwnId(String id) => isLocalId(id) || _uuid.hasMatch(id);
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-');

class Project {
  Project(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String get name =>
      isInbox ? 'Inbox' : raw['name'] as String? ?? 'Untitled project';
  String get color => raw['color'] as String? ?? 'charcoal';
  String? get parentId => raw['parent_id'] as String?;
  bool get isInbox => raw['inbox_project'] == true;
  bool get isFavorite => raw['is_favorite'] == true;
  bool get isArchived => raw['is_archived'] == true;
  bool get isShared => raw['is_shared'] == true;
  String get viewStyle => raw['view_style'] as String? ?? 'list';
  String get description => raw['description'] as String? ?? '';
  int get order =>
      (raw['child_order'] as num?)?.toInt() ??
      (raw['default_order'] as num?)?.toInt() ??
      0;
  String get orderKey => raw['order_key'] as String? ?? '';

  /// Whether the projects inside are folded away in the list of projects.
  bool get isCollapsed => raw['is_collapsed'] == true;
  String? get workspaceId => raw['workspace_id']?.toString();
  bool get isLocalOnly => isLocalId(id);
}

class Section {
  Section(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String get name => raw['name'] as String? ?? '';
  String get projectId => raw['project_id'] as String;
  int get order => (raw['section_order'] as num?)?.toInt() ?? 0;
  bool get isCollapsed => raw['is_collapsed'] == true;
  bool get isArchived => raw['is_archived'] == true;
}

class Label {
  Label(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String get name => raw['name'] as String? ?? '';
  String get color => raw['color'] as String? ?? 'charcoal';
  bool get isFavorite => raw['is_favorite'] == true;
  int get order => (raw['item_order'] as num?)?.toInt() ?? 0;
}

class SavedFilter {
  SavedFilter(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String get name => raw['name'] as String? ?? '';
  String get query => raw['query'] as String? ?? '';
  String get color => raw['color'] as String? ?? 'charcoal';
  bool get isFavorite => raw['is_favorite'] == true;
  int get order => (raw['item_order'] as num?)?.toInt() ?? 0;
  bool get isLocalOnly => isLocalId(id);
}

class Comment {
  Comment(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String? get taskId => raw['item_id'] as String?;
  String? get projectId => raw['project_id'] as String?;
  String get content => raw['content'] as String? ?? '';
  String? get authorId => raw['posted_uid']?.toString();
  DateTime get postedAt =>
      DateTime.tryParse(raw['posted_at'] as String? ?? '')?.toLocal() ??
      DateTime.now();
  Json? get attachment => (raw['file_attachment'] as Map?)?.cast();
}

class Reminder {
  Reminder(this.raw);
  final Json raw;
  String get id => raw['id'] as String;
  String get taskId => raw['item_id'] as String;
  String get type => raw['type'] as String? ?? 'relative';
  int get minuteOffset => (raw['minute_offset'] as num?)?.toInt() ?? 0;
  Due? get due => Due.fromJson(raw['due']);
  bool get isLocalOnly => isLocalId(id);

  /// The moment to notify, or null when the task no longer has a time.
  DateTime? fireAt(Task task) => switch (type) {
    'absolute' => due?.date,
    'relative' when task.due?.hasTime == true => task.due!.date.subtract(
      Duration(minutes: minuteOffset),
    ),
    _ => null,
  };
}

/// Todoist's named palette (API "Colors" page).
const todoistColors = <String, int>{
  'berry_red': 0xFFB8255F,
  'red': 0xFFDC4C3E,
  'orange': 0xFFC77100,
  'yellow': 0xFFB29104,
  'olive_green': 0xFF949C31,
  'lime_green': 0xFF65A33A,
  'green': 0xFF369307,
  'mint_green': 0xFF42A393,
  'teal': 0xFF148FAD,
  'sky_blue': 0xFF319DC0,
  'light_blue': 0xFF6988A4,
  'blue': 0xFF4180FF,
  'grape': 0xFF692EC2,
  'violet': 0xFFCA3FEE,
  'lavender': 0xFFA4698C,
  'magenta': 0xFFE05095,
  'salmon': 0xFFC9766F,
  'charcoal': 0xFF808080,
  'grey': 0xFF999999,
  'taupe': 0xFF8F7A69,
};
