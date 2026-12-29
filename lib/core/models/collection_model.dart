class ResearchCollection {
  const ResearchCollection({
    required this.id,
    required this.name,
    this.parentId,
    this.isGroup = false,
    this.iconName = 'folder',
    this.colorHex = '#475569',
    this.sortOrder = 0,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String? parentId;
  final bool isGroup;
  final String iconName;
  final String colorHex;
  final int sortOrder;
  final DateTime createdAt;

  ResearchCollection copyWith({
    String? id,
    String? name,
    String? parentId,
    bool clearParent = false,
    bool? isGroup,
    String? iconName,
    String? colorHex,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ResearchCollection(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      isGroup: isGroup ?? this.isGroup,
      iconName: iconName ?? this.iconName,
      colorHex: colorHex ?? this.colorHex,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'name': name,
    'parent_id': parentId,
    'is_group': isGroup ? 1 : 0,
    'icon_name': iconName,
    'color_hex': colorHex,
    'sort_order': sortOrder,
    'created_at': createdAt.toIso8601String(),
  };

  factory ResearchCollection.fromDbMap(Map<String, dynamic> map) {
    return ResearchCollection(
      id: map['id'] as String,
      name: map['name'] as String,
      parentId: map['parent_id'] as String?,
      isGroup: (map['is_group'] as int? ?? 0) == 1,
      iconName: map['icon_name'] as String? ?? 'folder',
      colorHex: map['color_hex'] as String? ?? '#475569',
      sortOrder: map['sort_order'] as int? ?? 0,
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class ResearchTag {
  const ResearchTag({
    required this.id,
    required this.name,
    this.colorHex = '#2563EB',
    required this.createdAt,
  });

  final String id;
  final String name;
  final String colorHex;
  final DateTime createdAt;

  ResearchTag copyWith({
    String? id,
    String? name,
    String? colorHex,
    DateTime? createdAt,
  }) {
    return ResearchTag(
      id: id ?? this.id,
      name: name ?? this.name,
      colorHex: colorHex ?? this.colorHex,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'name': name,
    'color_hex': colorHex,
    'created_at': createdAt.toIso8601String(),
  };

  factory ResearchTag.fromDbMap(Map<String, dynamic> map) {
    return ResearchTag(
      id: map['id'] as String,
      name: map['name'] as String,
      colorHex: map['color_hex'] as String? ?? '#2563EB',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class SmartCollectionRule {
  const SmartCollectionRule({
    required this.field,
    required this.operatorName,
    required this.value,
  });

  final String field; // title, author, tag, year, status, journal, keyword
  final String operatorName; // contains, equals, gte, lte
  final String value;

  Map<String, dynamic> toJson() => {
    'field': field,
    'operator': operatorName,
    'value': value,
  };

  factory SmartCollectionRule.fromJson(Map<String, dynamic> json) {
    return SmartCollectionRule(
      field: json['field'] as String? ?? 'title',
      operatorName: json['operator'] as String? ?? 'contains',
      value: json['value'] as String? ?? '',
    );
  }
}

class SmartCollection {
  const SmartCollection({
    required this.id,
    required this.name,
    required this.rules,
    this.matchAll = true,
    required this.createdAt,
  });

  final String id;
  final String name;
  final List<SmartCollectionRule> rules;
  final bool matchAll;
  final DateTime createdAt;
}
