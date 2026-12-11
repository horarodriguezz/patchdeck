/// A diagram of a review: Mermaid source (a `flowchart` / `graph` or a
/// `sequenceDiagram`) that the "Diagramas" view renders natively.
///
/// Only the source is stored; the kind is read from its first line, so the
/// same text can be pasted into any other Mermaid renderer.
class ReviewDiagram {
  ReviewDiagram({
    required this.id,
    required this.title,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String source;
  final DateTime createdAt;
  final DateTime updatedAt;

  DiagramKind get kind => diagramKindOf(source);

  ReviewDiagram copyWith({String? title, String? source}) => ReviewDiagram(
    id: id,
    title: title ?? this.title,
    source: source ?? this.source,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'source': source,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory ReviewDiagram.fromJson(Map<String, dynamic> j) => ReviewDiagram(
    id: j['id'] as String,
    title: j['title'] as String? ?? 'Diagrama',
    source: j['source'] as String? ?? '',
    createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
    updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '') ?? DateTime.now(),
  );
}

enum DiagramKind { flowchart, sequence, unknown }

/// The first meaningful line decides: `flowchart …` / `graph …` or
/// `sequenceDiagram`. Comments (`%%`) and front matter are skipped.
DiagramKind diagramKindOf(String source) {
  var inFrontMatter = false;
  for (final raw in source.split('\n')) {
    final line = raw.trim();
    if (line == '---') {
      inFrontMatter = !inFrontMatter;
      continue;
    }
    if (inFrontMatter || line.isEmpty || line.startsWith('%%')) continue;
    final word = line.split(RegExp(r'[\s;]')).first;
    if (word == 'flowchart' || word == 'graph') return DiagramKind.flowchart;
    if (word == 'sequenceDiagram') return DiagramKind.sequence;
    return DiagramKind.unknown;
  }
  return DiagramKind.unknown;
}

/// Starting points offered by "Nuevo diagrama".
const String flowchartTemplate = '''flowchart TD
  A[Request] --> B{¿Autenticado?}
  B -- sí --> C[Controller]
  B -- no --> D([401])
  C --> E[(Base de datos)]''';

const String sequenceTemplate = '''sequenceDiagram
  participant C as Cliente
  participant API
  participant DB as Base de datos
  C->>+API: POST /login
  API->>DB: buscar usuario
  DB-->>API: usuario
  alt credenciales válidas
    API-->>C: 200 + token
  else inválidas
    API-->>C: 401
  end
  deactivate API''';
