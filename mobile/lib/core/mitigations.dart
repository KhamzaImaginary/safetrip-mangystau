/// Choosing mitigations for detected factors - port of core/safetrip/mitigations.py.
///
/// Conditions: `always` | `flag` | `not flag` | `name OP number|name` (OP: > >= < <= == !=),
/// joined with `and`. `param` is a template such as "{need_l}" filled from the same context.
library;

import 'dataset.dart';

final RegExp _cmp = RegExp(r'^\s*([A-Za-z_][\w.]*)\s*(>=|<=|==|!=|>|<)\s*(\S+)\s*$');
final RegExp _and = RegExp(r'\s+and\s+');
final RegExp _field = RegExp(r'\{(\w+)\}');

Object? _value(String token, Map<String, Object?> ctx) {
  if (ctx.containsKey(token)) return ctx[token];
  if (token == 'true' || token == 'false') return token == 'true';
  final d = double.tryParse(token);
  return d ?? token;
}

num? _asNum(Object? v) {
  if (v is bool) return v ? 1 : 0; // Python bools are ints
  if (v is num) return v;
  return null;
}

bool _op(String op, Object? a, Object? b) {
  final x = _asNum(a), y = _asNum(b);
  if (x != null && y != null) {
    switch (op) {
      case '>':
        return x > y;
      case '>=':
        return x >= y;
      case '<':
        return x < y;
      case '<=':
        return x <= y;
      case '==':
        return x == y;
      default:
        return x != y;
    }
  }
  if (op == '==') return a == b;
  if (op == '!=') return a != b;
  return false; // Python raises TypeError -> False
}

/// Python truthiness.
bool truthy(Object? v) {
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v.isNotEmpty;
  if (v is Iterable) return v.isNotEmpty;
  if (v is Map) return v.isNotEmpty;
  return true;
}

bool conditionHolds(String cond, Map<String, Object?> ctx) {
  final c = cond.trim().isEmpty ? 'always' : cond.trim();
  if (c == 'always') return true;
  for (final raw in c.split(_and)) {
    final term = raw.trim();
    final m = _cmp.firstMatch(term);
    bool ok;
    if (m != null) {
      ok = _op(m.group(2)!, _value(m.group(1)!, ctx), _value(m.group(3)!, ctx));
    } else if (term.startsWith('not ')) {
      ok = !truthy(ctx[term.substring(4).trim()]);
    } else {
      ok = truthy(ctx[term]);
    }
    if (!ok) return false;
  }
  return true;
}

/// Python str() of a context value.
String pyStr(Object? v) {
  if (v == null) return 'None';
  if (v is bool) return v ? 'True' : 'False';
  if (v is double && v == v.truncateToDouble() && v.abs() < 1e16) return '${v.toInt()}.0';
  return '$v';
}

String renderParam(String template, Map<String, Object?> ctx) {
  if (template.isEmpty) return '';
  for (final m in _field.allMatches(template)) {
    if (!ctx.containsKey(m.group(1))) return template; // Python KeyError -> template unchanged
  }
  return template.replaceAllMapped(_field, (m) => pyStr(ctx[m.group(1)]));
}

/// Chosen mitigations {code, param, text: {ru,kk,en}, factor} in factor order,
/// each (code, param) once per trip.
List<Map<String, dynamic>> selectMitigations(List<Map<String, dynamic>> factors, List<Mitigation> table) {
  final chosen = <String, Map<String, dynamic>>{};
  for (final f in factors) {
    final ctx = <String, Object?>{
      ...Map<String, Object?>.from(f['evidence'] as Map),
      ...Map<String, Object?>.from((f['_ctx'] as Map?) ?? const {}),
      'segment': f['segment'],
      'day': f['day'],
    };
    for (final m in table) {
      if (m.factor != f['code'] || !conditionHolds(m.condition, ctx)) continue;
      final param = renderParam(m.param, ctx);
      final key = '${m.code}\u0000$param';
      chosen.putIfAbsent(
          key,
          () => {
                'code': m.code,
                'param': param,
                'text': {for (final e in m.text.entries) e.key: e.value.replaceAll('{param}', param)},
                'factor': f['code'],
              });
    }
  }
  return chosen.values.toList();
}
