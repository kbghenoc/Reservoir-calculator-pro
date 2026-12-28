
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:fl_chart/fl_chart.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ReservoirApp());
}

const Color navy = Color(0xFF102033);
const Color teal = Color(0xFF087F8C);
const Color background = Color(0xFFF3F6FA);

class ReservoirApp extends StatelessWidget {
  const ReservoirApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Reservoir Calculator Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: teal),
        scaffoldBackgroundColor: background,
        appBarTheme: const AppBarTheme(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.blueGrey.shade50),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.blueGrey.shade100),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.blueGrey.shade100),
          ),
        ),
      ),
      home: const StudiesPage(),
    );
  }
}

// -----------------------------------------------------------------------------
// MODEL
// -----------------------------------------------------------------------------

class Study {
  final String id;
  String company;
  String field;
  String reservoir;
  String well;
  String unitSystem;
  DateTime createdAt;
  final Map<String, double> values;
  final List<Map<String, dynamic>> history;

  Study({
    required this.id,
    required this.company,
    required this.field,
    required this.reservoir,
    required this.well,
    required this.unitSystem,
    required this.createdAt,
    Map<String, double>? values,
    List<Map<String, dynamic>>? history,
  })  : values = values ?? defaultValues(),
        history = history ?? [];

  static Map<String, double> defaultValues() => {
        'API': 32,
        'gamma_g': 0.70,
        'Pr': 2500,
        'Pb': 0,
        'T': 210,
        'Rs': 0,
        'Rsb': 0,
        'Bo': 0,
        'mu_od': 0,
        'mu_o': 0,
        'Z': 0.90,
        'Bg': 0,
        'phi': 18,
        'k': 100,
        'h': 30,
        'A': 500,
        'Sw': 25,
        'So': 75,
        'Sg': 0,
        'OOIP': 0,
        'q_o': 800,
        'q_w': 100,
        'WC': 11.11,
        'GOR': 500,
        'Pwf': 1800,
        'Di': 20,
        'b': 0.5,
      };

  double get(String key) => values[key] ?? 0;
  void set(String key, double value) => values[key] = value;

  Map<String, dynamic> toJson() => {
        'id': id,
        'company': company,
        'field': field,
        'reservoir': reservoir,
        'well': well,
        'unitSystem': unitSystem,
        'createdAt': createdAt.toIso8601String(),
        'values': values,
        'history': history,
      };

  factory Study.fromJson(Map<String, dynamic> json) {
    final raw = Map<String, dynamic>.from(json['values'] ?? {});
    return Study(
      id: json['id']?.toString() ?? DateTime.now().microsecondsSinceEpoch.toString(),
      company: json['company']?.toString() ?? '',
      field: json['field']?.toString() ?? '',
      reservoir: json['reservoir']?.toString() ?? '',
      well: json['well']?.toString() ?? '',
      unitSystem: json['unitSystem']?.toString() ?? 'FIELD',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ?? DateTime.now(),
      values: raw.map((key, value) => MapEntry(key, (value as num).toDouble())),
      history: List<Map<String, dynamic>>.from(json['history'] ?? []),
    );
  }
}

// -----------------------------------------------------------------------------
// STORAGE
// -----------------------------------------------------------------------------

class StudyStorage {
  static Future<File> get _file async {
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/reservoir_calculator_pro');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return File('${folder.path}/studies.json');
  }

  static Future<List<Study>> load() async {
    try {
      final file = await _file;
      if (!await file.exists()) return [];
      final decoded = jsonDecode(await file.readAsString()) as List;
      return decoded
          .map((item) => Study.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<Study> studies) async {
    final file = await _file;
    await file.writeAsString(
      jsonEncode(studies.map((study) => study.toJson()).toList()),
      flush: true,
    );
  }
}

// -----------------------------------------------------------------------------
// PVT / RESERVOIR CALCULATIONS
// Units used internally: FIELD (psi, degF, ft, acres, bbl/day).
// -----------------------------------------------------------------------------

class Pvt {
  static void _checkPositive(String name, double value) {
    if (!value.isFinite || value <= 0) {
      throw Exception('$name doit être supérieur à zéro.');
    }
  }

  static double rsStanding({
    required double pressurePsi,
    required double gasGravity,
    required double api,
    required double temperatureF,
  }) {
    _checkPositive('Pression', pressurePsi);
    _checkPositive('Densité relative du gaz', gasGravity);
    if (api < 10 || api > 60) throw Exception('API doit être compris entre 10 et 60.');
    if (temperatureF <= -460) throw Exception('Température absolue invalide.');
    final x = 0.0125 * api - 0.00091 * temperatureF;
    return gasGravity *
        pow(((pressurePsi / 18.2) + 1.4) * pow(10, x), 1.2048).toDouble();
  }

  static double bubblePointStanding({
    required double rs,
    required double gasGravity,
    required double api,
    required double temperatureF,
  }) {
    _checkPositive('Rs', rs);
    _checkPositive('Densité relative du gaz', gasGravity);
    if (api < 10 || api > 60) throw Exception('API doit être compris entre 10 et 60.');
    final x = 0.0125 * api - 0.00091 * temperatureF;
    final result = 18.2 *
        (pow(rs / gasGravity, 0.83) / pow(10, x) - 1.4).toDouble();
    if (!result.isFinite || result <= 0) {
      throw Exception('Résultat Pb invalide. Vérifie les données d’entrée.');
    }
    return result;
  }

  static double oilFormationVolumeFactor({
    required double rs,
    required double gasGravity,
    required double api,
    required double temperatureF,
  }) {
    _checkPositive('Densité relative du gaz', gasGravity);
    if (api <= -131.5) throw Exception('API invalide.');
    final oilGravity = 141.5 / (api + 131.5);
    final result = 0.9759 +
        0.00012 *
            pow(rs * sqrt(gasGravity / oilGravity) + 1.25 * temperatureF, 1.2)
                .toDouble();
    if (!result.isFinite || result <= 0) throw Exception('Bo invalide.');
    return result;
  }

  static double ooip({
    required double areaAcres,
    required double netPayFt,
    required double porosityPercent,
    required double waterSaturationPercent,
    required double bo,
  }) {
    _checkPositive('Surface', areaAcres);
    _checkPositive('Épaisseur nette', netPayFt);
    _checkPositive('Bo', bo);
    if (porosityPercent <= 0 || porosityPercent > 100) {
      throw Exception('La porosité doit être entre 0 et 100 %.');
    }
    if (waterSaturationPercent < 0 || waterSaturationPercent > 100) {
      throw Exception('Sw doit être entre 0 et 100 %.');
    }
    return 7758 *
        areaAcres *
        netPayFt *
        (porosityPercent / 100) *
        (1 - waterSaturationPercent / 100) /
        bo /
        1000000;
  }

  static double arps(double qi, double declinePerYear, double b, double years) {
    if (qi < 0 || declinePerYear < 0 || b < 0 || years < 0) {
      throw Exception('Les paramètres du déclin ne peuvent pas être négatifs.');
    }
    final d = declinePerYear / 100;
    if (b.abs() < 1e-9) return qi * exp(-d * years);
    return qi / pow(1 + b * d * years, 1 / b);
  }

  static double waterCut(double qo, double qw) {
    if (qo < 0 || qw < 0) throw Exception('Les débits ne peuvent pas être négatifs.');
    if (qo + qw == 0) return 0;
    return 100 * qw / (qo + qw);
  }

  static int qualityScore(Study study) {
    var score = 100;
    final pr = study.get('Pr');
    final pb = study.get('Pb');
    final wc = study.get('WC');
    if (pr > 0 && pb > 0 && pr < pb) score -= 25;
    if (wc > 60) score -= 20;
    if (wc > 90) score -= 10;
    if (study.get('API') < 10 || study.get('API') > 60) score -= 20;
    final sum = study.get('Sw') + study.get('So') + study.get('Sg');
    if (sum > 0 && (sum < 98 || sum > 102)) score -= 15;
    return score.clamp(0, 100).toInt();
  }

  static List<String> warnings(Study s) {
    final result = <String>[];
    final saturation = s.get('Sw') + s.get('So') + s.get('Sg');
    if (saturation > 0 && (saturation < 98 || saturation > 102)) {
      result.add('Sw + So + Sg = ${saturation.toStringAsFixed(1)} %. Vérifier la somme des saturations.');
    }
    if (s.get('Pr') > 0 && s.get('Pb') > 0 && s.get('Pr') < s.get('Pb')) {
      result.add('La pression du réservoir est inférieure à la pression de bulle.');
    }
    if (s.get('WC') > 60) result.add('Water Cut élevé : vérifier la production d’eau.');
    if (s.get('API') < 10 || s.get('API') > 60) result.add('Densité API hors de la plage indicative 10–60.');
    return result;
  }
}

// -----------------------------------------------------------------------------
// STUDIES HOME
// -----------------------------------------------------------------------------

class StudiesPage extends StatefulWidget {
  const StudiesPage({super.key});
  @override
  State<StudiesPage> createState() => _StudiesPageState();
}

class _StudiesPageState extends State<StudiesPage> {
  List<Study> studies = [];
  bool loading = true;
  String search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await StudyStorage.load();
    if (!mounted) return;
    setState(() {
      studies = loaded;
      loading = false;
    });
  }

  Future<void> _save() async {
    await StudyStorage.save(studies);
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _createStudy() async {
    final company = TextEditingController();
    final field = TextEditingController();
    final reservoir = TextEditingController();
    final well = TextEditingController();
    String units = 'FIELD';


final result = await showDialog<bool>(
  context: context,
  builder: (dialogContext) => StatefulBuilder(
    builder: (context, setDialogState) => AlertDialog(
      title: const Text('Créer une étude'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: company,
              decoration: const InputDecoration(
                labelText: 'Société',
              ),
            ),
            const SizedBox(height: 10),

            TextField(
              controller: field,
              decoration: const InputDecoration(
                labelText: 'Champ pétrolier',
              ),
            ),
            const SizedBox(height: 10),

            TextField(
              controller: reservoir,
              decoration: const InputDecoration(
                labelText: 'Réservoir',
              ),
            ),
            const SizedBox(height: 10),

            TextField(
              controller: well,
              decoration: const InputDecoration(
                labelText: 'Puits (facultatif)',
              ),
            ),
            const SizedBox(height: 10),

            DropdownButtonFormField<String>(
              initialValue: units,
              decoration: const InputDecoration(
                labelText: 'Système d’unités',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'FIELD',
                  child: Text('FIELD — psi, °F, ft'),
                ),
                DropdownMenuItem(
                  value: 'SI',
                  child: Text('SI — bar, °C, m'),
                ),
              ],
              onChanged: (newValue) {
                setDialogState(() {
                  units = newValue ?? 'FIELD';
                });
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Créer'),
        ),
      ],
    ),
  ),
);

    if (result != true) return;
    if (company.text.trim().isEmpty || field.text.trim().isEmpty || reservoir.text.trim().isEmpty) {
      _message('Saisis au minimum la société, le champ et le réservoir.');
      return;
    }

    final study = Study(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      company: company.text.trim(),
      field: field.text.trim(),
      reservoir: reservoir.text.trim(),
      well: well.text.trim(),
      unitSystem: units,
      createdAt: DateTime.now(),
    );
    setState(() => studies.insert(0, study));
    await _save();
  }

  Future<void> _deleteStudy(Study study) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cette étude ?'),
        content: Text('${study.field} — ${study.reservoir}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => studies.removeWhere((item) => item.id == study.id));
      await _save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = studies.where((s) {
      final q = search.toLowerCase();
      return s.company.toLowerCase().contains(q) ||
          s.field.toLowerCase().contains(q) ||
          s.reservoir.toLowerCase().contains(q) ||
          s.well.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RESERVOIR CALCULATOR PRO', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            Text('Gestion des études et analyses PVT', style: TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createStudy,
        backgroundColor: teal,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Nouvelle étude'),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    onChanged: (value) => setState(() => search = value),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Rechercher une société, un champ ou un réservoir...',
                    ),
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.oil_barrel, size: 64, color: teal.withValues(alpha: 0.65)),
                                const SizedBox(height: 12),
                                const Text('Aucune étude trouvée', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                const Text('Crée une étude pour commencer les calculs.'),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final study = filtered[index];
                            final score = Pvt.qualityScore(study);
                            final color = score >= 85 ? Colors.green : score >= 60 ? Colors.orange : Colors.red;
                            return Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: ListTile(
                                contentPadding: const EdgeInsets.all(12),
                                leading: CircleAvatar(
                                  backgroundColor: navy,
                                  child: Text(
                                    study.company.isEmpty ? 'R' : study.company[0].toUpperCase(),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                title: Text('${study.field} — ${study.reservoir}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                subtitle: Text('${study.company} • ${study.well.isEmpty ? 'Puits non précisé' : study.well}\n${study.unitSystem} • ${study.history.length} points historiques'),
                                isThreeLine: true,
                                trailing: PopupMenuButton<String>(
                                  onSelected: (value) {
                                    if (value == 'delete') _deleteStudy(study);
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                                  ],
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text('$score/100', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                                      const Text('QC', style: TextStyle(fontSize: 10)),
                                    ],
                                  ),
                                ),
                                onTap: () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(builder: (_) => StudyWorkspace(study: study, onChanged: _save)),
                                  );
                                  if (mounted) setState(() {});
                                  await _save();
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

// -----------------------------------------------------------------------------
// WORKSPACE
// -----------------------------------------------------------------------------

class StudyWorkspace extends StatefulWidget {
  final Study study;
  final Future<void> Function() onChanged;
  const StudyWorkspace({super.key, required this.study, required this.onChanged});

  @override
  State<StudyWorkspace> createState() => _StudyWorkspaceState();
}

class _StudyWorkspaceState extends State<StudyWorkspace> with SingleTickerProviderStateMixin {
  late final TabController tabs;
  Study get study => widget.study;

  @override
  void initState() {
    super.initState();
    tabs = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> _persist() async {
    await widget.onChanged();
    if (mounted) setState(() {});
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  double _displayValue(String key) {
    final value = study.get(key);
    if (study.unitSystem != 'SI') return value;
    if (key == 'Pr' || key == 'Pb' || key == 'Pwf') return value / 14.5038;
    if (key == 'T') return (value - 32) / 1.8;
    if (key == 'h') return value / 3.28084;
    return value;
  }

  double _internalValue(String key, double value) {
    if (study.unitSystem != 'SI') return value;
    if (key == 'Pr' || key == 'Pb' || key == 'Pwf') return value * 14.5038;
    if (key == 'T') return value * 1.8 + 32;
    if (key == 'h') return value * 3.28084;
    return value;
  }

  String _unit(String key) {
    if (study.unitSystem == 'SI') {
      if (key == 'Pr' || key == 'Pb' || key == 'Pwf') return 'bar';
      if (key == 'T') return '°C';
      if (key == 'h') return 'm';
    }
    const units = {
      'API': '°API', 'gamma_g': '-', 'Pr': 'psi', 'Pb': 'psi', 'T': '°F',
      'Rs': 'scf/STB', 'Rsb': 'scf/STB', 'Bo': 'bbl/STB', 'phi': '%',
      'k': 'mD', 'h': 'ft', 'A': 'acres', 'Sw': '%', 'So': '%', 'Sg': '%',
      'OOIP': 'MMSTB', 'q_o': 'STB/j', 'q_w': 'STB/j', 'WC': '%',
      'GOR': 'scf/STB', 'Pwf': 'psi', 'Di': '%/an', 'b': '-',
      'mu_od': 'cP', 'mu_o': 'cP', 'Z': '-', 'Bg': 'ft³/scf',
    };
    return units[key] ?? '';
  }

  static const Map<String, String> labels = {
    'API': 'Densité API',
    'gamma_g': 'Densité relative du gaz',
    'Pr': 'Pression réservoir',
    'Pb': 'Pression de bulle',
    'T': 'Température réservoir',
    'Rs': 'Solution gas-oil ratio',
    'Rsb': 'Rs au point de bulle',
    'Bo': 'Facteur volumétrique huile',
    'mu_od': 'Viscosité huile morte',
    'mu_o': 'Viscosité huile vive',
    'Z': 'Facteur de compressibilité gaz',
    'Bg': 'Facteur volumétrique gaz',
    'phi': 'Porosité',
    'k': 'Perméabilité',
    'h': 'Épaisseur nette',
    'A': 'Surface du réservoir',
    'Sw': 'Saturation en eau',
    'So': 'Saturation en huile',
    'Sg': 'Saturation en gaz',
    'OOIP': 'Huile initiale en place',
    'q_o': 'Débit huile',
    'q_w': 'Débit eau',
    'WC': 'Water Cut',
    'GOR': 'GOR de production',
    'Pwf': 'Pression fond de puits',
    'Di': 'Déclin annuel',
    'b': 'Exposant Arps',
  };

  String _category(String key) {
    if (['API', 'Pr', 'Pb', 'T', 'Rs', 'Rsb', 'Bo', 'mu_od', 'mu_o'].contains(key)) return 'Huile';
    if (['gamma_g', 'Z', 'Bg', 'GOR'].contains(key)) return 'Gaz';
    if (['phi', 'k', 'h', 'A', 'Sw', 'So', 'Sg', 'OOIP'].contains(key)) return 'Réservoir';
    return 'Production';
  }

  Future<void> _editParameter(String key) async {
    final controller = TextEditingController(text: _displayValue(key).toStringAsFixed(4));
    final result = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$key — ${labels[key] ?? key}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(labelText: 'Valeur (${_unit(key)})'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(controller.text.replaceAll(',', '.'));
              if (parsed == null || !parsed.isFinite) return;
              Navigator.pop(context, parsed);
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (result == null) return;
    study.set(key, _internalValue(key, result));
    await _persist();
  }

  Future<void> _calculate(String key) async {
    try {
      double result;
      switch (key) {
        case 'Rs':
          result = Pvt.rsStanding(
            pressurePsi: study.get('Pr'),
            gasGravity: study.get('gamma_g'),
            api: study.get('API'),
            temperatureF: study.get('T'),
          );
          break;
        case 'Pb':
          result = Pvt.bubblePointStanding(
            rs: study.get('Rsb') > 0 ? study.get('Rsb') : study.get('Rs'),
            gasGravity: study.get('gamma_g'),
            api: study.get('API'),
            temperatureF: study.get('T'),
          );
          break;
        case 'Bo':
          result = Pvt.oilFormationVolumeFactor(
            rs: study.get('Rs'),
            gasGravity: study.get('gamma_g'),
            api: study.get('API'),
            temperatureF: study.get('T'),
          );
          break;
        case 'OOIP':
          result = Pvt.ooip(
            areaAcres: study.get('A'),
            netPayFt: study.get('h'),
            porosityPercent: study.get('phi'),
            waterSaturationPercent: study.get('Sw'),
            bo: study.get('Bo'),
          );
          break;
        case 'WC':
          result = Pvt.waterCut(study.get('q_o'), study.get('q_w'));
          break;
        default:
          _toast('Aucun calcul automatique n’est associé à $key. Modifie la valeur manuellement.');
          return;
      }
      study.set(key, result);
      await _persist();
      _toast('$key calculé : ${result.toStringAsFixed(4)} ${_unit(key)}');
    } catch (error) {
      _toast('Calcul impossible : $error');
    }
  }

  
Future<void> _addHistory() async {
  final pressure = TextEditingController(
    text: study.get('Pr').toStringAsFixed(1),
  );
  final qo = TextEditingController(
    text: study.get('q_o').toStringAsFixed(1),
  );
  final qw = TextEditingController(
    text: study.get('q_w').toStringAsFixed(1),
  );
  final gor = TextEditingController(
    text: study.get('GOR').toStringAsFixed(1),
  );

  try {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ajouter un point historique'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pressure,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Pression (psi)',
                  prefixIcon: Icon(Icons.speed),
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: qo,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Débit huile (STB/j)',
                  prefixIcon: Icon(Icons.water_drop),
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: qw,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Débit eau (STB/j)',
                  prefixIcon: Icon(Icons.opacity),
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: gor,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'GOR (scf/STB)',
                  prefixIcon: Icon(Icons.analytics_outlined),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.add),
            label: const Text('Ajouter'),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;

    double read(TextEditingController controller) {
      return double.tryParse(
            controller.text.trim().replaceAll(',', '.'),
          ) ??
          double.nan;
    }

    final p = read(pressure);
    final oil = read(qo);
    final water = read(qw);
    final ratio = read(gor);

    if ([p, oil, water, ratio].any(
      (value) => !value.isFinite || value < 0,
    )) {
      _toast('Entre des nombres valides et positifs.');
      return;
    }

    if (oil + water <= 0) {
      _toast('Le débit total huile + eau doit être supérieur à zéro.');
      return;
    }

    study.history.add({
      'date': DateTime.now().toIso8601String(),
      'pressure': p,
      'qo': oil,
      'qw': water,
      'gor': ratio,
      'wc': Pvt.waterCut(oil, water),
    });

    await _persist();

    if (!mounted) return;
    _toast('Point historique enregistré avec succès.');
  } finally {
    pressure.dispose();
    qo.dispose();
    qw.dispose();
    gor.dispose();
  }
}

Future<void> _exportCsv() async {
  try {
    final buffer = StringBuffer();

    // Paramètres de l'étude
    buffer.writeln('Parametre;Valeur;Unite');

    for (final entry in study.values.entries) {
      buffer.writeln(
        '${entry.key};${entry.value};${_unit(entry.key)}',
      );
    }

    // Historique des mesures
    buffer.writeln();
    buffer.writeln(
      'Date;Pression_psi;Debit_huile_STB_j;'
      'Debit_eau_STB_j;GOR;Water_Cut',
    );

    for (final row in study.history) {
      buffer.writeln(
        '${row['date']};'
        '${row['pressure']};'
        '${row['qo']};'
        '${row['qw']};'
        '${row['gor']};'
        '${row['wc']}',
      );
    }

    final dir = await getApplicationDocumentsDirectory();

    final safeField = study.field.replaceAll(
      RegExp(r'[^\w-]'),
      '_',
    );

    final file = File(
      '${dir.path}/Reservoir_$safeField.csv',
    );

    // Écriture avec encodage UTF-8
    await file.writeAsString(
      '\uFEFF${buffer.toString()}',
      encoding: utf8,
      flush: true,
    );

    await Share.shareXFiles(
      [XFile(file.path)],
      text: 'Données de ${study.field}',
    );
  } catch (e) {
    if (!mounted) return;
    _toast('Erreur lors de l’export CSV : $e');
  }
}

  Future<void> _exportJson() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/Etude_${study.field.replaceAll(' ', '_')}.json');
    await file.writeAsString(jsonEncode(study.toJson()), flush: true);
    await Share.shareXFiles([XFile(file.path)], text: 'Sauvegarde de ${study.field}');
  }


Future<void> _exportPdf() async {
  try {
    final doc = pw.Document();
    final score = Pvt.qualityScore(study);
    final warnings = Pvt.warnings(study);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            'RESERVOIR CALCULATOR PRO',
            style: pw.TextStyle(
              fontSize: 19,
              fontWeight: pw.FontWeight.bold,
            ),
          ),

          pw.SizedBox(height: 6),

          pw.Text('Société : ${study.company}'),
          pw.Text(
            'Champ : ${study.field} | '
            'Réservoir : ${study.reservoir} | '
            'Puits : ${study.well}',
          ),
          pw.Text('Date : ${study.createdAt.toLocal()}'),

          pw.SizedBox(height: 12),

          pw.Text('Contrôle de cohérence indicatif : $score/100'),

          pw.SizedBox(height: 14),

          pw.Text(
            'PARAMÈTRES',
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
            ),
          ),

          pw.TableHelper.fromTextArray(
            headers: ['Paramètre', 'Valeur interne', 'Unité'],
            data: study.values.entries.map((entry) {
              return [
                entry.key,
                entry.value.toStringAsFixed(4),
                _unit(entry.key),
              ];
            }).toList(),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.blueGrey100,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
            ),
          ),

          pw.SizedBox(height: 14),

          pw.Text(
            'AVERTISSEMENTS',
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
            ),
          ),

          ...warnings.map(
            (warning) => pw.Bullet(text: warning),
          ),

          if (warnings.isEmpty)
            pw.Text(
              'Aucun avertissement selon les contrôles simples intégrés.',
            ),

          pw.SizedBox(height: 14),

          pw.Text(
            'HISTORIQUE',
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
            ),
          ),

          pw.TableHelper.fromTextArray(
            headers: [
              'Date',
              'P (psi)',
              'Qo',
              'Qw',
              'GOR',
              'WC (%)',
            ],
            data: study.history.map((row) {
              return [
                row['date'].toString().substring(0, 10),
                '${row['pressure']}',
                '${row['qo']}',
                '${row['qw']}',
                '${row['gor']}',
                '${row['wc']}',
              ];
            }).toList(),
            cellStyle: const pw.TextStyle(fontSize: 8),
          ),

          pw.SizedBox(height: 12),

          pw.Text(
            'Note : les corrélations empiriques et les contrôles '
            'automatiques doivent être validés avec les données PVT '
            'du laboratoire et les références techniques applicables.',
            style: const pw.TextStyle(
              fontSize: 8,
              color: PdfColors.grey700,
            ),
          ),
        ],
      ),
    );

    await Printing.layoutPdf(
      onLayout: (format) async => doc.save(),
    );
  } catch (e) {
    if (!mounted) return;
    _toast('Erreur lors de la génération du PDF : $e');
  }
}

  Widget _dashboard() {
    final score = Pvt.qualityScore(study);
    final warnings = Pvt.warnings(study);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('${study.field} — ${study.reservoir}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
        Text('${study.company} • ${study.well.isEmpty ? 'Puits non précisé' : study.well}', style: const TextStyle(color: Colors.blueGrey)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [navy, teal]),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('INDICATEUR DE COHÉRENCE', style: TextStyle(color: Colors.white70, fontSize: 11)),
                    SizedBox(height: 5),
                    Text('Contrôles de saisie', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              Text('$score/100', style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _metric('Pression réservoir', '${_displayValue('Pr').toStringAsFixed(1)} ${_unit('Pr')}', Icons.speed, teal),
        _metric('Pression de bulle', '${_displayValue('Pb').toStringAsFixed(1)} ${_unit('Pb')}', Icons.bubble_chart, Colors.orange),
        _metric('Water Cut', '${study.get('WC').toStringAsFixed(1)} %', Icons.water_drop, Colors.blue),
        _metric('Huile en place', '${study.get('OOIP').toStringAsFixed(3)} MMSTB', Icons.oil_barrel, Colors.brown),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Contrôles et avertissements', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (warnings.isEmpty)
                  const Text('Aucun avertissement détecté par les contrôles simples.')
                else
                  ...warnings.map((warning) => Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.warning_amber, color: Colors.orange, size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(warning)),
                          ],
                        ),
                      )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(onPressed: _exportPdf, icon: const Icon(Icons.picture_as_pdf), label: const Text('Rapport PDF')),
            OutlinedButton.icon(onPressed: _exportCsv, icon: const Icon(Icons.table_chart), label: const Text('Exporter CSV')),
            OutlinedButton.icon(onPressed: _exportJson, icon: const Icon(Icons.backup), label: const Text('Sauvegarder JSON')),
          ],
        ),
      ],
    );
  }


  
Widget _metric(String title, String value, IconData icon, Color color) {
  return Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              icon,
              color: color,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.blueGrey,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}


  Widget _parameters() {
    final keys = study.values.keys.toList();
    final categories = ['Huile', 'Gaz', 'Réservoir', 'Production'];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Paramètres de l’étude', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        const Text('Touchez une ligne pour modifier une valeur. Les calculs automatiques disponibles sont indiqués.', style: TextStyle(color: Colors.blueGrey)),
        const SizedBox(height: 12),
        for (final category in categories) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(category.toUpperCase(), style: const TextStyle(color: teal, fontWeight: FontWeight.bold, letterSpacing: 1)),
          ),
          for (final key in keys.where((key) => _category(key) == category))
            Card(
              child: ListTile(
                dense: true,
                title: Text('$key — ${labels[key] ?? key}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${_displayValue(key).toStringAsFixed(4)} ${_unit(key)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (['Rs', 'Pb', 'Bo', 'OOIP', 'WC'].contains(key))
                      IconButton(
                        tooltip: 'Calculer',
                        onPressed: () => _calculate(key),
                        icon: const Icon(Icons.calculate, color: teal),
                      ),
                    const Icon(Icons.edit, size: 18, color: Colors.blueGrey),
                  ],
                ),
                onTap: () => _editParameter(key),
              ),
            ),
        ],
      ],
    );
  }

  Widget _history() {
    final rows = study.history;
    final spots = <FlSpot>[];
    for (var i = 0; i < rows.length; i++) {
      spots.add(FlSpot(i.toDouble(), (rows[i]['pressure'] as num).toDouble()));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(child: Text('Historique de production', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
            FilledButton.icon(onPressed: _addHistory, icon: const Icon(Icons.add), label: const Text('Ajouter')),
          ],
        ),
        const SizedBox(height: 14),
        if (rows.length >= 2)
          SizedBox(
            height: 220,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LineChart(
                  LineChartData(
                    gridData: const FlGridData(show: true),
                    titlesData: const FlTitlesData(
                      bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true)),
                      leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true)),
                      topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: spots,
                        isCurved: true,
                        color: teal,
                        barWidth: 3,
                        dotData: const FlDotData(show: true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('Ajoute au moins deux mesures pour afficher la courbe de pression.'))),
        const SizedBox(height: 12),
        for (final row in rows.reversed)
          Card(
            child: ListTile(
              leading: const Icon(Icons.analytics_outlined, color: teal),
              title: Text('Pression : ${row['pressure']} psi • GOR : ${row['gor']}'),
              subtitle: Text('Qo : ${row['qo']} STB/j • Qw : ${row['qw']} STB/j • WC : ${(row['wc'] as num).toStringAsFixed(2)} %\n${row['date']}'),
            ),
          ),
      ],
    );
  }

  Widget _reports() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Rapports et sauvegardes', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('Les fichiers sont générés localement puis partagés avec les applications disponibles sur ton appareil.'),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.picture_as_pdf, color: Colors.red, size: 30),
            title: const Text('Rapport technique PDF'),
            subtitle: const Text('Synthèse, paramètres, avertissements et historique.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _exportPdf,
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.table_chart, color: Colors.green, size: 30),
            title: const Text('Données CSV'),
            subtitle: const Text('Ouverture possible dans Excel ou LibreOffice.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _exportCsv,
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.backup, color: teal, size: 30),
            title: const Text('Sauvegarde JSON'),
            subtitle: const Text('Copie des données de cette étude.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _exportJson,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(study.reservoir, maxLines: 1, overflow: TextOverflow.ellipsis),
        bottom: TabBar(
          controller: tabs,
          isScrollable: true,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(icon: Icon(Icons.dashboard), text: 'Vue générale'),
            Tab(icon: Icon(Icons.tune), text: 'Paramètres'),
            Tab(icon: Icon(Icons.show_chart), text: 'Historique'),
            Tab(icon: Icon(Icons.description), text: 'Rapports'),
          ],
        ),
      ),
      body: TabBarView(
        controller: tabs,
        children: [
          _dashboard(),
          _parameters(),
          _history(),
          _reports(),
        ],
      ),
    );
  }
}
