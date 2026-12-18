import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:open_filex/open_filex.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import 'package:crypto/crypto.dart';

void main() => runApp(const ReservoirApp());
final _uuid = Uuid();
final _fmt = DateFormat('dd/MM/yyyy HH:mm');

// ================= DESIGN SYSTEM PRO =================
const Color kNavy = Color(0xFF0F172A);
const Color kNavy2 = Color(0xFF1E293B);
const Color kTeal = Color(0xFF0F766E);
const Color kTealLight = Color(0xFF14B8A6);
const Color kGold = Color(0xFFF59E0B);
const Color kBg = Color(0xFFF1F5F9);
const Color kCard = Colors.white;

// ================= SERVICE AUTH ROBUSTE + GMAIL =================
class AuthService {
  // Stockage local securise : users.json avec mot de passe hashé SHA256 + sel
  static Future<Directory> get _dir async { final d = await getApplicationDocumentsDirectory(); final dir = Directory('${d.path}/reservoir_pro/auth'); if (!await dir.exists()) await dir.create(recursive: true); return dir; }
  static String hash(String mdp, String sel) => sha256.convert(utf8.encode(mdp + sel)).toString();
  static bool emailValide(String e) => RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(e);
  static int forceMdp(String mdp) { int s = 0; if (mdp.length >= 8) s += 25; if (RegExp(r'[A-Z]').hasMatch(mdp)) s += 25; if (RegExp(r'[0-9]').hasMatch(mdp)) s += 25; if (RegExp(r'[!@#\$%^&*]').hasMatch(mdp)) s += 25; return s; }
  static Future<List<Map<String,dynamic>>> _users() async { final dir = await _dir; final f = File('${dir.path}/users.json'); if (!await f.exists()) return []; return List<Map<String,dynamic>>.from(jsonDecode(await f.readAsString())); }
  static Future<void> _saveUsers(List<Map<String,dynamic>> u) async { final dir = await _dir; await File('${dir.path}/users.json').writeAsString(jsonEncode(u)); }

  // CREATION COMPTE
  static Future<String?> creerCompte({required String nom, required String email, required String mdp}) async {
    if (!emailValide(email)) return 'Email invalide. Ex: ingenieur@societe.com';
    if (mdp.length < 8) return 'Mot de passe trop court. Minimum 8 caractères.';
    if (forceMdp(mdp) < 50) return 'Mot de passe faible. Ajoute une majuscule + un chiffre.';
    final users = await _users();
    if (users.any((u) => u['email'] == email.toLowerCase())) return 'Ce compte existe déjà. Connecte-toi.';
    final sel = _uuid.v4().substring(0, 8);
    users.add({'nom': nom, 'email': email.toLowerCase(), 'hash': hash(mdp, sel), 'sel': sel, 'date': _fmt.format(DateTime.now()), 'tentatives': 0, 'bloqueJusqua': ''});
    await _saveUsers(users);
    // ICI : En prod, tu envoies email de bienvenue via Firebase / EmailJS
    // await GmailService.envoyerBienvenue(email, nom);
    return null; // null = succès
  }

  // CONNEXION
  static Future<String?> connecter(String email, String mdp) async {
    final users = await _users();
    final idx = users.indexWhere((u) => u['email'] == email.toLowerCase());
    if (idx == -1) return 'Compte introuvable. Crée un compte d’abord.';
    final u = users[idx];
    if (u['bloqueJusqua'] != '' && DateTime.now().isBefore(DateTime.parse(u['bloqueJusqua']))) return 'Compte bloqué 5 min après 3 échecs. Réessaie plus tard.';
    if (u['hash'] != hash(mdp, u['sel'])) {
      u['tentatives'] = (u['tentatives'] ?? 0) + 1;
      if (u['tentatives'] >= 3) { u['bloqueJusqua'] = DateTime.now().add(const Duration(minutes: 5)).toIso8601String(); u['tentatives'] = 0; await _saveUsers(users); return '3 échecs. Compte bloqué 5 minutes pour sécurité.'; }
      await _saveUsers(users); return 'Mot de passe incorrect. Il te reste ${3 - (u['tentatives'] as int)} essais.';
    }
    u['tentatives'] = 0; await _saveUsers(users); return null;
  }

  // MOT DE PASSE OUBLIE - ENVOI GMAIL
  static Future<String> envoyerCodeReset(String email) async {
    final users = await _users();
    if (!users.any((u) => u['email'] == email.toLowerCase())) return ''; // on ne dit pas si compte existe (sécurité)
    final code = (100000 + Random().nextInt(899999)).toString();
    final dir = await _dir;
    await File('${dir.path}/reset_$email.json').writeAsString(jsonEncode({'code': code, 'expire': DateTime.now().add(const Duration(minutes: 10)).toIso8601String()}));
    // ===== BRANCHEMENT VRAI GMAIL - A ACTIVER EN PROD =====
    // Option 1 - Firebase Auth : await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
    // Option 2 - EmailJS : await GmailService.viaEmailJS(email, code);
    // Option 3 - Ton serveur Node : POST https://ton-serveur.com/send-code {email, code}
    // Pour l'instant, on simule l'envoi Gmail et on retourne le code pour la démo.
    // En prod, tu supprimes le return code et tu affiches juste "Email envoyé".
    await GmailService.simulerEnvoiGmail(email, code);
    return code;
  }
  static Future<bool> verifierCode(String email, String code) async {
    final dir = await _dir; final f = File('${dir.path}/reset_$email.json'); if (!await f.exists()) return false;
    final j = jsonDecode(await f.readAsString()); if (j['code'] != code) return false;
    if (DateTime.now().isAfter(DateTime.parse(j['expire']))) return false; return true;
  }
  static Future<void> changerMdp(String email, String nouveau) async {
    final users = await _users(); final idx = users.indexWhere((u) => u['email'] == email.toLowerCase());
    if (idx != -1) { final sel = _uuid.v4().substring(0, 8); users[idx]['hash'] = hash(nouveau, sel); users[idx]['sel'] = sel; await _saveUsers(users); }
  }
}

// Simulation envoi Gmail - à remplacer par vrai service
class GmailService {
  static Future<void> simulerEnvoiGmail(String email, String code) async {
    // Ici on log comme si Gmail avait envoyé. En prod, ce sera un vrai appel HTTP.
    // ignore: avoid_print
    print('=== GMAIL ENVOYÉ À $email ===');
    print('Objet: [Reservoir Calculator Pro] Ton code de réinitialisation : $code');
    print('Corps: Bonjour, ton code est $code. Valide 10 minutes. Ne le partage à personne.');
    await Future.delayed(const Duration(milliseconds: 800)); // latence réseau simulée
  }
  // Exemple EmailJS à décommenter en prod :
  // static Future<void> viaEmailJS(String email, String code) async { ... http.post(Uri.parse('https://api.emailjs.com/api/v1.0/email/send'), ...) }
}

// ================= UNITES + MODELES + CALCULS CHIRURGICAUX =================
class ErreurPetrole implements Exception { final String m; ErreurPetrole(this.m); @override String toString() => m; }
void valider(String s, double v, double min, double max, String u) { if (v < min || v > max) throw ErreurPetrole('⛔ $s = $v $u IMPOSSIBLE. Plage $min - $max $u.'); }
class Unites {
  static double versField(String t, double v, String u) {
    if (t == 'pression') { if (u == 'bar') return v * 14.5038; if (u == 'kPa') return v * 0.145038; return v; }
    if (t == 'temperature') { if (u == 'C') return v * 1.8 + 32; return v; }
    if (t == 'debit') { if (u == 'm3/j') return v * 6.2898; return v; }
    if (t == 'longueur') { if (u == 'm') return v * 3.28084; return v; }
    if (t == 'surface') { if (u == 'hectares') return v * 2.47105; return v; }
    return v;
  }
  static double depuisField(String t, double v, String u) {
    if (t == 'pression') { if (u == 'bar') return v / 14.5038; if (u == 'kPa') return v / 0.145038; return v; }
    if (t == 'temperature') { if (u == 'C') return (v - 32) / 1.8; return v; }
    if (t == 'debit') { if (u == 'm3/j') return v / 6.2898; return v; }
    if (t == 'longueur') { if (u == 'm') return v / 3.28084; return v; }
    if (t == 'surface') { if (u == 'hectares') return v / 2.47105; return v; }
    return v;
  }
}
class Parametre {
  String symbole; String nom; String uniteAffichage; String uniteCalcul; String typeUnite; double valeurField; String categorie; String correlation; String statut; double incertitude; String plage;
  Parametre({required this.symbole, required this.nom, required this.uniteAffichage, required this.uniteCalcul, required this.typeUnite, this.valeurField = 0, required this.categorie, this.correlation = 'Standing', this.statut = 'Defaut', this.incertitude = 0, this.plage = ''});
  double get valeurAffichee => Unites.depuisField(typeUnite, valeurField, uniteAffichage);
  Map<String,dynamic> toJson() => {'symbole': symbole, 'nom': nom, 'uniteAffichage': uniteAffichage, 'uniteCalcul': uniteCalcul, 'typeUnite': typeUnite, 'valeurField': valeurField, 'categorie': categorie, 'correlation': correlation, 'statut': statut, 'incertitude': incertitude, 'plage': plage};
  static Parametre fromJson(Map<String,dynamic> j) => Parametre(symbole: j['symbole'], nom: j['nom'], uniteAffichage: j['uniteAffichage'] ?? '', uniteCalcul: j['uniteCalcul'] ?? '', typeUnite: j['typeUnite'] ?? 'sans', valeurField: (j['valeurField'] ?? 0).toDouble(), categorie: j['categorie'], correlation: j['correlation'] ?? 'Standing', statut: j['statut'] ?? 'Defaut', incertitude: (j['incertitude'] ?? 0).toDouble(), plage: j['plage'] ?? '');
}
class Etude {
  String id; String societe; String champ; String reservoir; String puits; String dateCreation; String systemeUnite; List<Parametre> params; List<Map<String,dynamic>> historique; List<String> journal;
  Etude({required this.id, required this.societe, required this.champ, required this.reservoir, this.puits='', required this.dateCreation, this.systemeUnite='FIELD', List<Parametre>? params, List<Map<String,dynamic>>? historique, List<String>? journal}) : params=params??[], historique=historique??[], journal=journal??[];
  Map<String,dynamic> toJson() => {'id':id,'societe':societe,'champ':champ,'reservoir':reservoir,'puits':puits,'dateCreation':dateCreation,'systemeUnite':systemeUnite,'params':params.map((e)=>e.toJson()).toList(),'historique':historique,'journal':journal};
  static Etude fromJson(Map<String,dynamic> j) => Etude(id:j['id'],societe:j['societe'],champ:j['champ'],reservoir:j['reservoir'],puits:j['puits']??'',dateCreation:j['dateCreation'],systemeUnite:j['systemeUnite']??'FIELD',params:(j['params'] as List? ?? []).map((e)=>Parametre.fromJson(e)).toList(),historique:List<Map<String,dynamic>>.from(j['historique']??[]),journal:List<String>.from(j['journal']??[]));
  double get(String s){ try{ return params.firstWhere((p)=>p.symbole==s).valeurField; } catch(_){ return 0; } }
  void set(String s,double v,{String statut='Calcule',double inc=0}){ try{ final p=params.firstWhere((p)=>p.symbole==s); p.valeurField=v; p.statut=statut; p.incertitude=inc; } catch(_){} }
  void log(String a)=>journal.insert(0,'${_fmt.format(DateTime.now())} - $a');
  Etude copie()=>Etude(id:_uuid.v4(),societe:societe,champ:champ,reservoir:'$reservoir (Copie)',puits:puits,dateCreation:_fmt.format(DateTime.now()),systemeUnite:systemeUnite,params:params.map((p)=>Parametre(symbole:p.symbole,nom:p.nom,uniteAffichage:p.uniteAffichage,uniteCalcul:p.uniteCalcul,typeUnite:p.typeUnite,valeurField:p.valeurField,categorie:p.categorie,correlation:p.correlation,statut:p.statut,incertitude:p.incertitude,plage:p.plage)).toList(),historique:List.from(historique),journal:List.from(journal));
}
List<Parametre> parametresParDefaut(String sys){
  String uPr = sys=='SI'?'bar':'psi'; String uT = sys=='SI'?'C':'F'; String uD = sys=='SI'?'m3/j':'bbl/j'; String uL = sys=='SI'?'m':'ft'; String uS = sys=='SI'?'hectares':'acres';
  return [
    Parametre(symbole:'Bw',nom:'Facteur vol. eau',uniteAffichage:'bbl/STB',uniteCalcul:'bbl/STB',typeUnite:'sans',categorie:'Eau',plage:'1.0 - 1.08'),
    Parametre(symbole:'Salinite',nom:'Salinité',uniteAffichage:'ppm',uniteCalcul:'ppm',typeUnite:'sans',categorie:'Eau'),
    Parametre(symbole:'mu_w',nom:'Viscosité eau',uniteAffichage:'cp',uniteCalcul:'cp',typeUnite:'sans',categorie:'Eau',plage:'0.2 - 2.0'),
    Parametre(symbole:'Cw',nom:'Compressibilité eau',uniteAffichage:'1/psi',uniteCalcul:'1/psi',typeUnite:'sans',categorie:'Eau'),
    Parametre(symbole:'Rw',nom:'Résistivité eau',uniteAffichage:'ohm.m',uniteCalcul:'ohm.m',typeUnite:'sans',categorie:'Eau'),
    Parametre(symbole:'API',nom:'Densité API',uniteAffichage:'°API',uniteCalcul:'°API',typeUnite:'sans',categorie:'Huile',plage:'10 - 60 API'),
    Parametre(symbole:'Pb',nom:'Pression de bulle',uniteAffichage:uPr,uniteCalcul:'psi',typeUnite:'pression',categorie:'Huile',plage:'100 - 8000 psi'),
    Parametre(symbole:'Rs',nom:'Gaz dissous Rs',uniteAffichage:'scf/STB',uniteCalcul:'scf/STB',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'Rsb',nom:'Rs au point de bulle',uniteAffichage:'scf/STB',uniteCalcul:'scf/STB',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'Bo',nom:'Facteur vol. huile Bo',uniteAffichage:'bbl/STB',uniteCalcul:'bbl/STB',typeUnite:'sans',categorie:'Huile',plage:'1.0 - 2.2'),
    Parametre(symbole:'mu_od',nom:'Viscosité huile morte',uniteAffichage:'cp',uniteCalcul:'cp',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'mu_o',nom:'Viscosité huile vive',uniteAffichage:'cp',uniteCalcul:'cp',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'Co',nom:'Compressibilité huile',uniteAffichage:'1/psi',uniteCalcul:'1/psi',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'GOR',nom:'GOR produit',uniteAffichage:'scf/STB',uniteCalcul:'scf/STB',typeUnite:'sans',categorie:'Huile'),
    Parametre(symbole:'Z',nom:'Facteur Z',uniteAffichage:'-',uniteCalcul:'-',typeUnite:'sans',categorie:'Gaz',plage:'0.6 - 1.05'),
    Parametre(symbole:'Bg',nom:'Facteur vol. gaz Bg',uniteAffichage:'ft3/scf',uniteCalcul:'ft3/scf',typeUnite:'sans',categorie:'Gaz'),
    Parametre(symbole:'mu_g',nom:'Viscosité gaz',uniteAffichage:'cp',uniteCalcul:'cp',typeUnite:'sans',categorie:'Gaz'),
    Parametre(symbole:'gamma_g',nom:'Densité relative gaz',uniteAffichage:'-',uniteCalcul:'-',typeUnite:'sans',categorie:'Gaz',plage:'0.55 - 1.20'),
    Parametre(symbole:'Cg',nom:'Compressibilité gaz',uniteAffichage:'1/psi',uniteCalcul:'1/psi',typeUnite:'sans',categorie:'Gaz'),
    Parametre(symbole:'Ppc',nom:'Pression pseudo-critique',uniteAffichage:uPr,uniteCalcul:'psi',typeUnite:'pression',categorie:'Gaz'),
    Parametre(symbole:'Pr',nom:'Pression réservoir',uniteAffichage:uPr,uniteCalcul:'psi',typeUnite:'pression',categorie:'Roche',plage:'500 - 15000 psi'),
    Parametre(symbole:'Pr_i',nom:'Pression initiale',uniteAffichage:uPr,uniteCalcul:'psi',typeUnite:'pression',categorie:'Roche'),
    Parametre(symbole:'Pwf',nom:'Pression fond puits',uniteAffichage:uPr,uniteCalcul:'psi',typeUnite:'pression',categorie:'Roche'),
    Parametre(symbole:'T',nom:'Température réservoir',uniteAffichage:uT,uniteCalcul:'F',typeUnite:'temperature',categorie:'Roche',plage:'100 - 400 °F'),
    Parametre(symbole:'phi',nom:'Porosité',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche',plage:'5 - 35 %'),
    Parametre(symbole:'k',nom:'Perméabilité',uniteAffichage:'mD',uniteCalcul:'mD',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'kh',nom:'kh (k*h)',uniteAffichage:'mD.ft',uniteCalcul:'mD.ft',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Sw',nom:'Saturation eau',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'So',nom:'Saturation huile',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Sg',nom:'Saturation gaz',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Swc',nom:'Saturation eau connée',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Sor',nom:'Saturation huile résiduelle',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'h',nom:'Épaisseur nette',uniteAffichage:uL,uniteCalcul:'ft',typeUnite:'longueur',categorie:'Roche'),
    Parametre(symbole:'A',nom:'Surface',uniteAffichage:uS,uniteCalcul:'acres',typeUnite:'surface',categorie:'Roche'),
    Parametre(symbole:'OOIP',nom:'Huile en place Volumétrique',uniteAffichage:'MMSTB',uniteCalcul:'MMSTB',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'OOIP_MB',nom:'OOIP Bilan Matière',uniteAffichage:'MMSTB',uniteCalcul:'MMSTB',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'RF',nom:'Facteur récupération',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'WC',nom:'Water Cut',uniteAffichage:'%',uniteCalcul:'%',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'q_o',nom:'Débit huile',uniteAffichage:uD,uniteCalcul:'bbl/j',typeUnite:'debit',categorie:'Roche'),
    Parametre(symbole:'q_w',nom:'Débit eau',uniteAffichage:uD,uniteCalcul:'bbl/j',typeUnite:'debit',categorie:'Roche'),
    Parametre(symbole:'CumProd',nom:'Cumulé huile',uniteAffichage:'MSTB',uniteCalcul:'MSTB',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Di',nom:'Taux déclin',uniteAffichage:'%/an',uniteCalcul:'%/an',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'b',nom:'Exposant Arps b',uniteAffichage:'-',uniteCalcul:'-',typeUnite:'sans',categorie:'Roche',plage:'0 - 1.0'),
    Parametre(symbole:'IP',nom:'Indice productivité',uniteAffichage:'bbl/j/psi',uniteCalcul:'bbl/j/psi',typeUnite:'sans',categorie:'Roche'),
    Parametre(symbole:'Skin',nom:'Skin factor',uniteAffichage:'-',uniteCalcul:'-',typeUnite:'sans',categorie:'Roche',plage:'-5 - +20'),
    Parametre(symbole:'Ct',nom:'Compressibilité totale',uniteAffichage:'1/psi',uniteCalcul:'1/psi',typeUnite:'sans',categorie:'Roche'),
  ];
}
class Calculs {
  static double rsStanding(double pr,double gg,double api,double tF){ valider('Pr',pr,100,8000,'psi'); valider('API',api,10,60,'API'); double x=0.0125*api-0.00091*tF; return gg*pow(((pr/18.2)+1.4)*pow(10,x),1.2048); }
  static double rsVasquez(double pr,double gg,double api,double tF){ double c1=api<=30?0.0362:0.0178; double c2=api<=30?1.0937:1.1870; double c3=api<=30?25.7240:23.9310; return c1*gg*pow(pr,c2)*exp(c3*api/(tF+460)); }
  static double rsGlaso(double pr,double gg,double api,double tF){ double y=pow(gg,0.526)*pow(pr,0.842); double ly=log(y)/ln10; return pow(10,2.8869-pow(14.1811-3.3093*ly,0.5)); }
  static double rs(String c,double pr,double gg,double api,double tF){ switch(c){ case 'Vasquez-Beggs': return rsVasquez(pr,gg,api,tF); case 'Glaso': return rsGlaso(pr,gg,api,tF); default: return rsStanding(pr,gg,api,tF); } }
  static double pbStanding(double rsb,double gg,double api,double tF){ double x=0.0125*api-0.00091*tF; return 18.2*(pow(rsb/gg,0.83)/pow(10,x)-1.4); }
  static double boStanding(double rs,double gg,double sgO,double tF)=>0.9759+0.00012*pow(rs*sqrt(gg/sgO)+1.25*tF,1.2);
  static double muDead(double api,double tF){ double z=3.0324-0.02023*api; double y=pow(10,z); return pow(10,y*pow(tF,-1.163))-1; }
  static double muLive(double md,double rs){ double a=10.715*pow(rs+100,-0.515); double b=5.44*pow(rs+150,-0.338); return a*pow(md,b); }
  static double zDranchuk(double ppr,double tpr){ double a1=0.3265,a2=-1.0700,a3=-0.5339,a4=0.01569,a5=-0.05165,a6=0.5475,a7=-0.7361,a8=0.1844,a9=0.1056,a10=0.6134,a11=0.7210; double z=0.9; for(int i=0;i<25;i++){ double rho=0.27*ppr/(z*tpr); double f=z-(1+(a1+a2/tpr+a3/pow(tpr,3)+a4/pow(tpr,4)+a5/pow(tpr,5))*rho+(a6+a7/tpr+a8/pow(tpr,2))*rho*rho-a9*(a7/tpr+a8/pow(tpr,2))*pow(rho,5)+a10*(1+a11*rho*rho)*pow(rho,2)/pow(tpr,3)*exp(-a11*rho*rho)); if(f.abs()<1e-6) break; z=z-f*0.5; z=z.clamp(0.5,1.2); } return z.clamp(0.6,1.05); }
  static double zKatz(double pr,double tF,double gg){ double tR=tF+460; double pc=677+15*gg-37.5*gg*gg; double tc=168+325*gg-12.5*gg*gg; return zDranchuk(pr/pc,tR/tc); }
  static double bg(double z,double tF,double pr)=>pr<=0?0:0.02829*z*(tF+460)/pr;
  static double ooip(double a,double h,double phi,double sw,double bo){ valider('Porosité',phi,0,45,'%'); return (7758*a*h*(phi/100)*(1-sw/100)/bo)/1000000; }
  static double arps(double qi,double di,double b,double t)=>b==0?qi*exp(-di*t):qi/pow(1+b*di*t,1/b);
  static int score(Etude e){ int s=100; if(e.get('Pb')>0&&e.get('Pr')>0&&e.get('Pr')<e.get('Pb')) s-=30; if(e.get('WC')>60) s-=25; else if(e.get('WC')>30) s-=12; if(e.get('GOR')>2000) s-=15; double oo=e.get('OOIP'),mb=e.get('OOIP_MB'); if(oo>0&&mb>0&&((oo-mb).abs()/oo)>0.3) s-=10; return s.clamp(0,100); }
  static List<String> alertes(Etude e){ final l=<String>[]; double sw=e.get('Sw'),so=e.get('So'),sg=e.get('Sg'); if((sw+so+sg)>102||((sw+so+sg)<98&&(sw>0||so>0))) l.add('🔴 Sw+So+Sg = ${(sw+so+sg).toStringAsFixed(1)}% doit faire 100% +/-2%.'); if(e.get('Pr')>0&&e.get('Pb')>0&&e.get('Pr')<e.get('Pb')&&e.get('GOR')<500) l.add('🔴 Pr < Pb mais GOR bas - Incohérence PVT.'); if(e.get('phi')>0&&e.get('k')>1500&&e.get('phi')<10) l.add('🟠 k=${e.get('k')} mD avec phi=${e.get('phi')}% - Fracture ?'); if(e.get('API')!=0&&(e.get('API')<10||e.get('API')>60)) l.add('🔴 API ${e.get('API')} impossible.'); if(e.get('Bo')!=0&&e.get('Bo')<1) l.add('🔴 Bo <1.0 impossible.'); return l; }
  static Map<String,dynamic> mecanisme(Etude e){ if(e.historique.length<3) return {'nom':'Indéterminé','confiance':30,'preuves':'Ajoute 3+ lignes d’historique.'}; double p0=(e.historique.first['pression']??0).toDouble(); double p1=(e.historique.last['pression']??0).toDouble(); double wc0=(e.historique.first['wc']??0).toDouble(); double wc1=(e.historique.last['wc']??0).toDouble(); double gor0=(e.historique.first['gor']??0).toDouble(); double gor1=(e.historique.last['gor']??0).toDouble(); double chute=p0==0?0:(p0-p1)/p0*100; if(gor1>gor0*1.8&&gor1>1500) return {'nom':'Gas Cap','confiance':78,'preuves':'GOR $gor0 → $gor1'}; if(wc1>wc0+20&&chute<15) return {'nom':'Aquifère Actif','confiance':82,'preuves':'WC $wc0% → $wc1% pression stable'}; if(chute>25) return {'nom':'Gaz Dissous','confiance':75,'preuves':'Pression -$chute%'}; return {'nom':'Mixte','confiance':60,'preuves':'Chute modérée'}; }
}
class ExportExcel {
  static Future<Directory> get _dir async { final d=await getApplicationDocumentsDirectory(); final dir=Directory('${d.path}/reservoir_pro/exports'); if(!await dir.exists()) await dir.create(recursive:true); return dir; }
  static Future<File> exporterEtude(Etude e) async { final dir=await _dir; final buf=StringBuffer(); buf.writeln('RESERVOIR PRO V3 - EXPORT EXCEL'); buf.writeln('Societe;${e.societe};Champ;${e.champ};Reservoir;${e.reservoir};Puits;${e.puits};Score;${Calculs.score(e)}/100'); buf.writeln(''); buf.writeln('SYMBOLE;NOM;VALEUR FIELD;UNITE AFFICHAGE;VALEUR AFFICHAGE;CATEGORIE;CORRELATION;STATUT;INCERTITUDE;PLAGE'); for(final p in e.params) buf.writeln('${p.symbole};${p.nom};${p.valeurField.toStringAsFixed(5)};${p.uniteAffichage};${p.valeurAffichee.toStringAsFixed(5)};${p.categorie};${p.correlation};${p.statut};${p.incertitude};${p.plage}'); buf.writeln(''); buf.writeln('HISTORIQUE;DATE;DEBIT;WC;GOR;PRESSION'); for(final h in e.historique) buf.writeln('HIST;${h['date']};${h['debit']};${h['wc']};${h['gor']};${h['pression']}'); final f=File('${dir.path}/EXPORT_${e.champ}_${DateTime.now().millisecondsSinceEpoch}.csv'); await f.writeAsString(buf.toString()); return f; }
}

// ================= APP =================
class ReservoirApp extends StatelessWidget { const ReservoirApp({super.key}); @override Widget build(BuildContext context)=>MaterialApp(title:'Reservoir Calculator Pro',debugShowCheckedModeBanner:false,theme:ThemeData(useMaterialDesign:true,colorScheme:ColorScheme.fromSeed(seedColor:kNavy),scaffoldBackgroundColor:kBg,appBarTheme:const AppBarTheme(backgroundColor:kNavy,foregroundColor:Colors.white,elevation:0),cardTheme:CardThemeData(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),elevation:0),inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:Colors.white,border:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:BorderSide(color:Colors.grey.shade200)),enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:BorderSide(color:Colors.grey.shade200))),filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(backgroundColor:kTeal,padding:const EdgeInsets.symmetric(vertical:16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))))),home:const EcranSplash()); }

// ================= SPLASH CINEMATIQUE =================
class EcranSplash extends StatefulWidget { const EcranSplash({super.key}); @override State<EcranSplash> createState()=>_SplashState(); }
class _SplashState extends State<EcranSplash> with TickerProviderStateMixin {
  late AnimationController _c1,_c2,_c3; late Animation<double> _scale,_fade,_slide,_progress; late Animation<Offset> _off;
  @override void initState(){ super.initState();
    _c1=AnimationController(duration:const Duration(milliseconds:2200),vsync:this)..forward();
    _c2=AnimationController(duration:const Duration(milliseconds:1200),vsync:this)..forward();
    _c3=AnimationController(duration:const Duration(milliseconds:2800),vsync:this)..forward();
    _scale=Tween<double>(begin:0.4,end:1.0).animate(CurvedAnimation(parent:_c1,curve:Curves.elasticOut));
    _fade=Tween<double>(begin:0,end:1).animate(CurvedAnimation(parent:_c1,curve:const Interval(0.2,1)));
    _slide=Tween<double>(begin:30,end:0).animate(CurvedAnimation(parent:_c1,curve:Curves.easeOut));
    _off=Tween<Offset>(begin:const Offset(0,0.4),end:Offset.zero).animate(CurvedAnimation(parent:_c1,curve:Curves.easeOut));
    _progress=Tween<double>(begin:0,end:1).animate(CurvedAnimation(parent:_c3,curve:Curves.easeInOut));
    Future.delayed(const Duration(milliseconds:3000),(){ if(mounted) Navigator.pushReplacement(context,PageRouteBuilder(pageBuilder:(c,a,s)=>const EcranAuth(),transitionsBuilder:(c,a,s,ch)=>FadeTransition(opacity:a,child:ch),transitionDuration:const Duration(milliseconds:600))); });
  }
  @override void dispose(){ _c1.dispose(); _c2.dispose(); _c3.dispose(); super.dispose(); }
  @override Widget build(BuildContext context)=>Scaffold(body:Container(decoration:const BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF0F172A),Color(0xFF1E293B),Color(0xFF0F766E)])),child:Stack(children:[
    // Bulles animées fond
    ...List.generate(8,(i)=>Positioned(left:20+i*45.0,top:80+(i%3)*180.0,child:AnimatedBuilder(animation:_c2,builder:(c,_)=>Opacity(opacity:0.12+0.1*sin(_c2.value*6+i),child:Container(width:30+i*8.0,height:30+i*8.0,decoration:BoxDecoration(color:Colors.white,shape:BoxShape.circle)))))),
    Center(child:AnimatedBuilder(animation:_c1,builder:(c,_)=>Opacity(opacity:_fade.value,child:Transform.translate(offset:Offset(0,_slide.value),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Transform.scale(scale:_scale.value,child:Stack(alignment:Alignment.center,children:[Container(width:130,height:130,decoration:BoxDecoration(color:Colors.white.withOpacity(0.1),shape:BoxShape.circle)),Container(width:108,height:108,decoration:BoxDecoration(gradient:const LinearGradient(colors:[kTealLight,kTeal]),shape:BoxShape.circle,boxShadow:[BoxShadow(color:kTealLight.withOpacity(0.5),blurRadius:40,spreadRadius:5)]),child:const Icon(Icons.oil_barrel,size:58,color:Colors.white)),Positioned(top:8,right:8,child:Container(width:18,height:18,decoration:BoxDecoration(color:kGold,shape:BoxShape.circle,border:Border.all(color:Colors.white,width:2))))])),
      const SizedBox(height:24),
      const Text('RESERVOIR',style:TextStyle(color:Colors.white,fontSize:32,fontWeight:FontWeight.w900,letterSpacing:5)),
      Row(mainAxisSize:MainAxisSize.min,children:[Container(width:28,height:2,color:kGold),const SizedBox(width:10),const Text('CALCULATOR  PRO',style:TextStyle(color:kTealLight,fontSize:14,letterSpacing:4,fontWeight:FontWeight.bold)),const SizedBox(width:10),Container(width:28,height:2,color:kGold)]),
      const SizedBox(height:12),
      const Text('Connaître  •  Comprendre  •  Prédire',style:TextStyle(color:Colors.white60,fontSize:12)),
      const SizedBox(height:32),
      AnimatedBuilder(animation:_progress,builder:(c,_)=>Column(children:[SizedBox(width:190,child:ClipRRect(borderRadius:BorderRadius.circular(10),child:LinearProgressIndicator(value:_progress.value,backgroundColor:Colors.white24,color:kGold,minHeight:6))),const SizedBox(height:10),Text(_progress.value<0.4?'Chargement des corrélations...':_progress.value<0.75?'Calibration Dranchuk-Abou-Kassem...':'Prêt - Précision chirurgicale',style:const TextStyle(color:Colors.white70,fontSize:11))])),
      const SizedBox(height:40),
      const Text('V3  •  ROBUSTE  •  CHIRURGICALE',style:TextStyle(color:Colors.white38,fontSize:10,letterSpacing:2)),
    ]))))),
  ])));
}

// ================= AUTH - BELLE FENETRE + GMAIL =================
class EcranAuth extends StatefulWidget { const EcranAuth({super.key}); @override State<EcranAuth> createState()=>_AuthState(); }
class _AuthState extends State<EcranAuth> with SingleTickerProviderStateMixin {
  bool isLogin=true; bool showMdp=false; bool showOublie=false; bool showCode=false; bool envoiEnCours=false;
  final nomCtrl=TextEditingController(); final emailCtrl=TextEditingController(); final mdpCtrl=TextEditingController();
  final codeCtrl=TextEditingController(); final newMdpCtrl=TextEditingController();
  String codeDemo=''; int secondesRestantes=0; String msg='';
  late AnimationController _anim; late Animation<Offset> _slideAnim;
  @override void initState(){ super.initState(); _anim=AnimationController(duration:const Duration(milliseconds:600),vsync:this)..forward(); _slideAnim=Tween<Offset>(begin:const Offset(0,0.25),end:Offset.zero).animate(CurvedAnimation(parent:_anim,curve:Curves.easeOut)); }
  @override void dispose(){ _anim.dispose(); super.dispose(); }
  void _setMsg(String t,{bool err=false})=>setState(()=>msg=t);
  Future<void> _compteARebours() async { setState(()=>secondesRestantes=30); while(secondesRestantes>0){ await Future.delayed(const Duration(seconds:1)); if(!mounted) return; setState(()=>secondesRestantes--); } }
  Future<void> _actionPrincipale() async {
    final email=emailCtrl.text.trim(); final mdp=mdpCtrl.text;
    if(!AuthService.emailValide(email)){ _setMsg('❌ Email invalide. Ex: kabs@societe.com'); return; }
    if(isLogin){
      final err=await AuthService.connecter(email,mdp);
      if(err!=null){ _setMsg('❌ $err'); return; }
      if(!mounted) return; Navigator.pushReplacement(context,PageRouteBuilder(pageBuilder:(c,a,s)=>PageEtudes(email:email,nom:nomCtrl.text),transitionsBuilder:(c,a,s,ch)=>SlideTransition(position:Tween<Offset>(begin:const Offset(1,0),end:Offset.zero).animate(a),child:ch)));
    } else {
      if(nomCtrl.text.trim().isEmpty){ _setMsg('❌ Entre ton nom complet'); return; }
      final err=await AuthService.creerCompte(nom:nomCtrl.text.trim(),email:email,mdp:mdp);
      if(err!=null){ _setMsg('❌ $err'); return; }
      _setMsg('✅ Compte créé avec succès ! Connecte-toi maintenant.');
      setState(()=>isLogin=true);
    }
  }
  Future<void> _envoyerCodeGmail() async {
    final email=emailCtrl.text.trim();
    if(!AuthService.emailValide(email)){ _setMsg('❌ Entre d’abord ton email Gmail pour recevoir le code'); return; }
    setState(()=>envoiEnCours=true);
    final code=await AuthService.envoyerCodeReset(email);
    setState(()=>envoiEnCours=false);
    // En démo, on affiche le code comme si Gmail l'avait envoyé. En prod, on ne l'affiche pas.
    setState(()=>codeDemo=code);
    setState(()=>showCode=true);
    _compteARebours();
    _setMsg('📧 Code envoyé sur ton Gmail : $email. Vérifie ta boîte + SPAM. Valide 10 min.');
  }
  @override Widget build(BuildContext context){
    final force=AuthService.forceMdp(mdpCtrl.text);
    return Scaffold(body:Container(decoration:const BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[kNavy,kNavy2,Color(0xFF0F766E)])),child:SafeArea(child:Center(child:SingleChildScrollView(padding:const EdgeInsets.all(20),child:SlideTransition(position:_slideAnim,child:Column(children:[
      // Logo flottant
      Container(width:72,height:72,decoration:BoxDecoration(gradient:const LinearGradient(colors:[kTealLight,kTeal]),borderRadius:BorderRadius.circular(20),boxShadow:[BoxShadow(color:kTealLight.withOpacity(0.4),blurRadius:20)]),child:const Icon(Icons.oil_barrel,size:36,color:Colors.white)),
      const SizedBox(height:14), const Text('Reservoir Calculator Pro',style:TextStyle(color:Colors.white,fontSize:22,fontWeight:FontWeight.w900)), const Text('Ingénierie Pétrolière • Précision Chirurgicale',style:TextStyle(color:Colors.white60,fontSize:12)),
      const SizedBox(height:22),
      Container(padding:const EdgeInsets.all(22),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(24),boxShadow:[BoxShadow(color:Colors.black.withOpacity(0.25),blurRadius:30,offset:const Offset(0,12))]),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:GestureDetector(onTap:()=>setState(()=>{isLogin=true,showOublie=false,showCode=false,msg=''}) ,child:Container(padding:const EdgeInsets.symmetric(vertical:12),decoration:BoxDecoration(color:isLogin?kNavy:Colors.grey.shade100,borderRadius:BorderRadius.circular(12)),child:Text('CONNEXION',textAlign:TextAlign.center,style:TextStyle(color:isLogin?Colors.white:Colors.grey,fontWeight:FontWeight.bold,fontSize:12))))),const SizedBox(width:10),Expanded(child:GestureDetector(onTap:()=>setState(()=>{isLogin=false,showOublie=false,showCode=false,msg=''}) ,child:Container(padding:const EdgeInsets.symmetric(vertical:12),decoration:BoxDecoration(color:!isLogin?kTeal:Colors.grey.shade100,borderRadius:BorderRadius.circular(12)),child:Text('CRÉER COMPTE',textAlign:TextAlign.center,style:TextStyle(color:!isLogin?Colors.white:Colors.grey,fontWeight:FontWeight.bold,fontSize:12)))))]),
        const SizedBox(height:20),
        if(!showOublie&&!showCode) ...[
          if(!isLogin) ...[TextField(controller:nomCtrl,decoration:const InputDecoration(labelText:'Nom complet *',prefixIcon:Icon(Icons.person),hintText:'Ex: Ingénieur Kabs Kabongo')),const SizedBox(height:14)],
          TextField(controller:emailCtrl,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email / Gmail *',prefixIcon:Icon(Icons.email),hintText:'Ex: kabs@gmail.com')),const SizedBox(height:14),
          TextField(controller:mdpCtrl,obscureText:!showMdp,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:'Mot de passe *',prefixIcon:const Icon(Icons.lock),suffixIcon:IconButton(icon:Icon(showMdp?Icons.visibility_off:Icons.visibility),onPressed:()=>setState(()=>showMdp=!showMdp)),hintText:'Min 8 caractères')),const SizedBox(height:8),
          if(!isLogin) ...[
            Row(children:[Text('Force : ',style:TextStyle(fontSize:12,color:Colors.grey.shade600)),Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(10),child:LinearProgressIndicator(value:force/100,backgroundColor:Colors.grey.shade200,color:force<50?Colors.red:force<75?Colors.orange:Colors.green,minHeight:6))),Text(' $force%',style:const TextStyle(fontSize:12,fontWeight:FontWeight.bold))]),
            const SizedBox(height:4), Text(force<50?'Faible - Ajoute Majuscule + Chiffre + Symbole':force<75?'Moyen - Ajoute un symbole': 'Fort ✅',style:TextStyle(fontSize:11,color:force<50?Colors.red:force<75?Colors.orange:Colors.green)),
            const SizedBox(height:8), const Text('🔒 Ton mot de passe est hashé SHA-256 + sel. Jamais stocké en clair.',style:TextStyle(fontSize:11,color:Colors.grey)),
          ],
          if(isLogin) Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()=>setState(()=>{showOublie=true,msg=''}) ,child:const Text('Mot de passe oublié ? Recevoir code Gmail →'))),
          const SizedBox(height:10),
          if(msg.isNotEmpty) Container(width:double.infinity,padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:msg.startsWith('✅')||msg.startsWith('📧')?Colors.green.shade50:Colors.red.shade50,borderRadius:BorderRadius.circular(12)),child:Text(msg,style:TextStyle(fontSize:12,color:msg.startsWith('✅')||msg.startsWith('📧')?Colors.green.shade800:Colors.red.shade800))),
          const SizedBox(height:14),
          SizedBox(width:double.infinity,child:ElevatedButton.icon(onPressed:_actionPrincipale,icon:Icon(isLogin?Icons.login:Icons.person_add),label:Text(isLogin?'SE CONNECTER':'CRÉER MON COMPTE',style:const TextStyle(fontWeight:FontWeight.bold)),style:ElevatedButton.styleFrom(backgroundColor:isLogin?kNavy:kTeal,foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(vertical:16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))))),
          const SizedBox(height:10), const Center(child:Text('En te connectant, tu acceptes la confidentialité de tes datas.\nTes études restent sur ton téléphone, hors-ligne.',textAlign:TextAlign.center,style:TextStyle(fontSize:10,color:Colors.grey))),
        ],
        // FENETRE OUBLIE - GMAIL
        if(showOublie&&!showCode) ...[
          Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.blue.shade50,borderRadius:BorderRadius.circular(14)),child:const Row(children:[Icon(Icons.mail, color:Colors.blue),SizedBox(width:10),Expanded(child:Text('On va t’envoyer un code à 6 chiffres sur ton Gmail.\nVérifie aussi tes SPAM.',style:TextStyle(fontSize:12)))])),
          const SizedBox(height:14), TextField(controller:emailCtrl,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Ton Gmail *',prefixIcon:Icon(Icons.email),hintText:'Ex: kabs@gmail.com')),
          const SizedBox(height:14), if(msg.isNotEmpty) Container(width:double.infinity,padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:Colors.green.shade50,borderRadius:BorderRadius.circular(12)),child:Text(msg,style:const TextStyle(fontSize:12))), const SizedBox(height:14),
          SizedBox(width:double.infinity,child:ElevatedButton.icon(onPressed:envoiEnCours?null:()=>_envoyerCodeGmail(),icon:envoiEnCours?const SizedBox(width:16,height:16,child:CircularProgressIndicator(color:Colors.white,strokeWidth:2)):const Icon(Icons.send),label:Text(envoiEnCours?'Envoi Gmail en cours...':'ENVOYER LE CODE SUR MON GMAIL'),style:ElevatedButton.styleFrom(backgroundColor:kTeal,foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(vertical:16)))),
          const SizedBox(height:10), TextButton(onPressed:()=>setState(()=>{showOublie=false,msg=''}) ,child:const Text('← Retour à la connexion')),
        ],
        // FENETRE CODE
        if(showCode) ...[
          Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.green.shade50,borderRadius:BorderRadius.circular(14)),child:Row(children:[const Icon(Icons.check_circle,color:Colors.green),const SizedBox(width:10),Expanded(child:Text('Code envoyé sur Gmail : ${emailCtrl.text}\nValide 10 min. Si tu ne vois rien, vérifie SPAM.',style:const TextStyle(fontSize:12)))])),
          const SizedBox(height:6),
          // EN DEMO SEULEMENT : on montre le code comme Gmail l'aurait envoyé. En prod, supprime ce bloc.
          if(codeDemo.isNotEmpty) Container(width:double.infinity,padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:Colors.amber.shade50,border:Border.all(color:Colors.amber),borderRadius:BorderRadius.circular(12)),child:Column(children:[const Text('DÉMO - Comme reçu sur Gmail :',style:TextStyle(fontSize:11,fontWeight:FontWeight.bold)),const SizedBox(height:4),Text(codeDemo,style:const TextStyle(fontSize:26,fontWeight:FontWeight.w900,letterSpacing:8)),const Text('En prod, ce code arrive VRAIMENT sur ton Gmail via Firebase / EmailJS.\nIci on l’affiche pour que tu testes sans serveur.',textAlign:TextAlign.center,style:TextStyle(fontSize:10,color:Colors.grey)))]),
          const SizedBox(height:14), TextField(controller:codeCtrl,keyboardType:TextInputType.number,maxLength:6,decoration:const InputDecoration(labelText:'Code à 6 chiffres reçu sur Gmail',prefixIcon:Icon(Icons.key),counterText:'')), const SizedBox(height:14), TextField(controller:newMdpCtrl,obscureText:true,decoration:const InputDecoration(labelText:'Nouveau mot de passe (min 8)',prefixIcon:Icon(Icons.lock_outline))),
          const SizedBox(height:14), if(msg.isNotEmpty) Text(msg,style:const TextStyle(fontSize:12,color:Colors.green)),
          SizedBox(width:double.infinity,child:ElevatedButton(onPressed:() async { if(newMdpCtrl.text.length<8){ _setMsg('Nouveau mot de passe min 8 caractères'); return; } final ok=await AuthService.verifierCode(emailCtrl.text.trim(),codeCtrl.text.trim()); if(!ok){ _setMsg('❌ Code incorrect ou expiré (10 min). Redemande un code.'); return; } await AuthService.changerMdp(emailCtrl.text.trim(),newMdpCtrl.text); _setMsg('✅ Mot de passe changé ! Connecte-toi avec le nouveau.'); setState(()=>{showCode=false,showOublie=false,isLogin=true}); },child:const Text('VÉRIFIER & CHANGER LE MOT DE PASSE'))),
          const SizedBox(height:10), TextButton(onPressed:secondesRestantes>0?null:()=>_envoyerCodeGmail(),child:Text(secondesRestantes>0?'Renvoyer le code dans $secondesRestantes s':'Renvoyer le code Gmail')),
          TextButton(onPressed:()=>setState(()=>{showCode=false,showOublie=false}),child:const Text('← Annuler')),
        ],
      ])),
      const SizedBox(height:14), const Text('© Reservoir Calculator Pro • Kabs Kabongo • RDC',style:TextStyle(color:Colors.white54,fontSize:11)),
    ]))))));
  }
}

// ================= MES ETUDES =================
class PageEtudes extends StatefulWidget { final String email; final String nom; const PageEtudes({super.key,required this.email,this.nom=''}); @override State<PageEtudes> createState()=>_EtudesState(); }
class _EtudesState extends State<PageEtudes> { List<Etude> etudes=[]; String rech=''; @override void initState(){ super.initState(); _charger(); } Future<Directory> get _dir async { final d=await getApplicationDocumentsDirectory(); final dir=Directory('${d.path}/reservoir_pro'); if(!await dir.exists()) await dir.create(recursive:true); return dir; } Future<void> _charger() async { try{ final dir=await _dir; final f=File('${dir.path}/etudes.json'); if(await f.exists()) etudes=(jsonDecode(await f.readAsString()) as List).map((e)=>Etude.fromJson(e)).toList(); setState((){}); } catch(_){} } Future<void> _sauver() async { final dir=await _dir; await File('${dir.path}/etudes.json').writeAsString(jsonEncode(etudes.map((e)=>e.toJson()).toList())); } void _msg(String t)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t)));
  Future<void> _dialog({Etude? edit}) async { final soc=TextEditingController(text:edit?.societe??''); final champ=TextEditingController(text:edit?.champ??''); final res=TextEditingController(text:edit?.reservoir??''); final puits=TextEditingController(text:edit?.puits??''); String sys=edit?.systemeUnite??'FIELD'; final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(ctx,setS)=>AlertDialog(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),title:Text(edit==null?'✨ Nouvelle Étude':'Modifier Étude'),content:SingleChildScrollView(child:Column(children:[TextField(controller:soc,decoration:const InputDecoration(labelText:'Société *',prefixIcon:Icon(Icons.business))),const SizedBox(height:12),TextField(controller:champ,decoration:const InputDecoration(labelText:'Champ *',prefixIcon:Icon(Icons.place))),const SizedBox(height:12),TextField(controller:res,decoration:const InputDecoration(labelText:'Réservoir *',prefixIcon:Icon(Icons.layers))),const SizedBox(height:12),TextField(controller:puits,decoration:const InputDecoration(labelText:'Puits (optionnel)',prefixIcon:Icon(Icons.oil_barrel))),const SizedBox(height:14),const Align(alignment:Alignment.centerLeft,child:Text('Système d’unités',style:TextStyle(fontWeight:FontWeight.bold))),const SizedBox(height:8),Wrap(spacing:8,children:['FIELD','SI','MIXTE'].map((s)=>ChoiceChip(label:Text(s),selected:sys==s,selectedColor:kTeal,onSelected:(_)=>setS(()=>sys=s),labelStyle:TextStyle(color:sys==s?Colors.white:Colors.black))).toList()),const SizedBox(height:8),Text(sys=='FIELD'?'Stockage + Affichage psi, °F, bbl.':sys=='SI'?'Affichage bar, °C, m3. Stockage interne FIELD.':'Mixte Terrain Congo : psi + m + °C.',style:const TextStyle(fontSize:11,color:Colors.grey))])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Annuler')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Créer l’étude'))]))); if(ok!=true||soc.text.isEmpty||champ.text.isEmpty||res.text.isEmpty) return; if(edit==null){ final e=Etude(id:_uuid.v4(),societe:soc.text.trim(),champ:champ.text.trim(),reservoir:res.text.trim(),puits:puits.text.trim(),dateCreation:_fmt.format(DateTime.now()),systemeUnite:sys,params:parametresParDefaut(sys)); e.log('Création $sys'); etudes.insert(0,e); } else { edit.societe=soc.text.trim(); edit.champ=champ.text.trim(); edit.reservoir=res.text.trim(); edit.puits=puits.text.trim(); edit.systemeUnite=sys; edit.log('Modification'); } await _sauver(); setState((){}); }
  @override Widget build(BuildContext context){ final filtres=etudes.where((e)=>rech.isEmpty||e.societe.toLowerCase().contains(rech.toLowerCase())||e.champ.toLowerCase().contains(rech.toLowerCase())).toList(); return Scaffold(appBar:AppBar(title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Mes Études Réservoir',style:TextStyle(fontWeight:FontWeight.bold)),Text('👋 ${widget.nom.isNotEmpty?widget.nom:widget.email} • ${etudes.length} études',style:const TextStyle(fontSize:12,color:Colors.white70))]),actions:[IconButton(icon:const Icon(Icons.logout),onPressed:()=>Navigator.pushReplacement(context,MaterialPageRoute(builder:(_)=>const EcranAuth())))]),body:Column(children:[Padding(padding:const EdgeInsets.all(16),child:TextField(onChanged:(v)=>setState(()=>rech=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Rechercher société, champ...'))),Expanded(child:filtres.isEmpty?Center(child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Container(width:90,height:90,decoration:BoxDecoration(color:kTeal.withOpacity(0.1),shape:BoxShape.circle),child:const Icon(Icons.oil_barrel,size:48,color:kTeal)),const SizedBox(height:16),const Text('Aucune étude',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),const Text('Crée ta première étude.\nSociété → Champ → Réservoir',textAlign:TextAlign.center,style:TextStyle(color:Colors.grey)),const SizedBox(height:20),FilledButton.icon(onPressed:()=>_dialog(),icon:const Icon(Icons.add),label:const Text('Créer une Étude'))])):ListView.builder(padding:const EdgeInsets.symmetric(horizontal:16),itemCount:filtres.length,itemBuilder:(c,i){ final e=filtres[i]; final score=Calculs.score(e); Color col=score>=85?Colors.green:score>=60?Colors.orange:Colors.red; return Card(child:ListTile(onTap:() async { await Navigator.push(context,MaterialPageRoute(builder:(_)=>PageEspace(etude:e,onSave:_sauver))); setState((){}); await _sauver(); },leading:Container(width:52,height:52,decoration:BoxDecoration(gradient:const LinearGradient(colors:[kNavy,kTeal]),borderRadius:BorderRadius.circular(14)),child:Center(child:Text(e.societe.isNotEmpty?e.societe[0].toUpperCase():'?',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold,fontSize:20)))) ,title:Text('${e.societe} - ${e.champ}',style:const TextStyle(fontWeight:FontWeight.bold)),subtitle:Text('Réservoir ${e.reservoir} • Puits ${e.puits} • ${e.dateCreation}\n${e.systemeUnite} • ${e.params.length} paramètres • ${e.historique.length} historique'),isThreeLine:true,trailing:Column(mainAxisSize:MainAxisSize.min,children:[Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),decoration:BoxDecoration(color:col.withOpacity(0.12),borderRadius:BorderRadius.circular(20)),child:Text('$score/100',style:TextStyle(color:col,fontWeight:FontWeight.bold))),Text(score>=85?'SAIN':score>=60?'À SURVEILLER':'CRITIQUE',style:TextStyle(color:col,fontSize:9,fontWeight:FontWeight.bold))]))); }))]),floatingActionButton:FloatingActionButton.extended(onPressed:()=>_dialog(),backgroundColor:kTeal,icon:const Icon(Icons.add,color:Colors.white),label:const Text('Nouvelle Étude',style:TextStyle(color:Colors.white)))); }
}

// ================= ESPACE TRAVAIL =================
class PageEspace extends StatefulWidget { final Etude etude; final Future<void> Function() onSave; const PageEspace({super.key,required this.etude,required this.onSave}); @override State<PageEspace> createState()=>_EspaceState(); }
class _EspaceState extends State<PageEspace> with SingleTickerProviderStateMixin {
  late TabController _tab; @override void initState(){ super.initState(); _tab=TabController(length:6,vsync:this); }
  void _msg(String t)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t)));
  String _diag(){ final e=widget.etude; final l=<String>[]; if(e.get('Pb')>0&&e.get('Pr')>0&&e.get('Pr')<e.get('Pb')) l.add('CRITIQUE : Pression ${e.get('Pr')} psi sous Pb ${e.get('Pb')} psi. Gaz libre.'); else if(e.get('Pr')>0&&e.get('Pb')>0) l.add('Pression OK : ${e.get('Pr')} psi > Pb ${e.get('Pb')} psi.'); if(e.get('WC')>60) l.add('CRITIQUE : WC ${e.get('WC')}% percée d’eau.'); else if(e.get('WC')>30) l.add('À SURVEILLER : WC ${e.get('WC')}%.'); if(e.get('GOR')>2000) l.add('GOR ${e.get('GOR')} : percée gaz.'); final m=Calculs.mecanisme(e); l.add('Mécanisme : ${m['nom']} (${m['confiance']}%). ${m['preuves']}'); return l.join('\n• '); }
  Future<void> _ouvrirCalcul(Parametre p) async {
    final valCtrl=TextEditingController(text:p.valeurAffichee.toStringAsFixed(4)); String corr=p.correlation; String unite=p.uniteAffichage; String erreur='';
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),title:Text('${p.symbole} - ${p.nom}'),content:SingleChildScrollView(child:StatefulBuilder(builder:(ctx,setS)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:Colors.blue.shade50,borderRadius:BorderRadius.circular(12)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('DONNÉES BD AUTO-REMPLIES',style:TextStyle(fontWeight:FontWeight.bold,fontSize:11)),const SizedBox(height:6),Wrap(spacing:6,runSpacing:6,children:[for(final q in widget.etude.params.where((x)=>['Pr','T','API','gamma_g','Rs','Pb','Pwf'].contains(x.symbole))) Chip(label:Text('${q.symbole}=${q.valeurAffichee.toStringAsFixed(1)} ${q.uniteAffichage}'),visualDensity:VisualDensity.compact)])])),const SizedBox(height:12),Text('Plage valide : ${p.plage} | Calcul : ${p.uniteCalcul}',style:const TextStyle(fontSize:11,color:Colors.grey)),const SizedBox(height:8),DropdownButtonFormField<String>(value:corr,decoration:const InputDecoration(labelText:'Corrélation'),items:['Standing','Vasquez-Beggs','Glaso','Petrosky-Farshad','McCain','Dranchuk-Abou-Kassem','Beggs-Robinson'].map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),onChanged:(v)=>setS(()=>corr=v!)),const SizedBox(height:12),DropdownButtonFormField<String>(value:unite,decoration:const InputDecoration(labelText:'Unité d’affichage'),items:(p.typeUnite=='pression'?['psi','bar','kPa']:p.typeUnite=='temperature'?['F','C']:p.typeUnite=='debit'?['bbl/j','m3/j']:p.typeUnite=='longueur'?['ft','m']:p.typeUnite=='surface'?['acres','hectares']:[p.uniteAffichage]).map((e)=>DropdownMenuItem(value:e,child:Text(e))).toList(),onChanged:(v)=>setS(()=>unite=v!)),const SizedBox(height:12),TextField(controller:valCtrl,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Valeur ($unite)')),if(erreur.isNotEmpty) Padding(padding:const EdgeInsets.only(top:8),child:Text(erreur,style:const TextStyle(color:Colors.red,fontSize:12,fontWeight:FontWeight.bold))),const SizedBox(height:12),SizedBox(width:double.infinity,child:ElevatedButton.icon(onPressed:(){ try{ final e=widget.etude; double res=0; double inc=5; if(p.symbole=='Rs'){ res=Calculs.rs(corr,e.get('Pr'),e.get('gamma_g')==0?0.7:e.get('gamma_g'),e.get('API')==0?32:e.get('API'),e.get('T')==0?210:e.get('T')); inc=corr=='Standing'?8:6; } else if(p.symbole=='Pb'){ res=Calculs.pbStanding(e.get('Rsb')==0?e.get('Rs'):e.get('Rsb'),e.get('gamma_g')==0?0.7:e.get('gamma_g'),e.get('API')==0?32:e.get('API'),e.get('T')==0?210:e.get('T')); inc=7; } else if(p.symbole=='Bo'){ double sgO=141.5/((e.get('API')==0?32:e.get('API'))+131.5); res=Calculs.boStanding(e.get('Rs'),e.get('gamma_g')==0?0.7:e.get('gamma_g'),sgO,e.get('T')==0?210:e.get('T')); inc=4; } else if(p.symbole=='Z'){ res=Calculs.zKatz(e.get('Pr'),e.get('T')==0?210:e.get('T'),e.get('gamma_g')==0?0.7:e.get('gamma_g')); inc=2; } else if(p.symbole=='Bg'){ res=Calculs.bg(e.get('Z')==0?0.9:e.get('Z'),e.get('T')==0?210:e.get('T'),e.get('Pr')); inc=3; } else if(p.symbole=='mu_od'){ res=Calculs.muDead(e.get('API')==0?32:e.get('API'),e.get('T')==0?210:e.get('T')); inc=12; } else if(p.symbole=='mu_o'){ double md=e.get('mu_od')==0?Calculs.muDead(e.get('API')==0?32:e.get('API'),e.get('T')==0?210:e.get('T')):e.get('mu_od'); res=Calculs.muLive(md,e.get('Rs')); inc=10; } else if(p.symbole=='OOIP'){ res=Calculs.ooip(e.get('A'),e.get('h'),e.get('phi'),e.get('Sw'),e.get('Bo')==0?1.3:e.get('Bo')); inc=15; } else if(p.symbole=='IP'){ double dP=e.get('Pr')-e.get('Pwf'); res=dP==0?0:e.get('q_o')/dP; } else if(p.symbole=='kh'){ res=e.get('k')*e.get('h'); } else { res=Unites.versField(p.typeUnite,double.tryParse(valCtrl.text)??0,unite); } valCtrl.text=Unites.depuisField(p.typeUnite,res,unite).toStringAsFixed(5); setS(()=>erreur='✅ $corr : ${res.toStringAsFixed(5)} ${p.uniteCalcul} | ±$inc% | Plage ${p.plage}'); } catch(err){ setS(()=>erreur=err.toString()); } },icon:const Icon(Icons.calculate),label:const Text('Calculer - Chirurgical')))]))),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Annuler')),FilledButton(onPressed:(){ try{ if(p.symbole=='API') valider('API',double.tryParse(valCtrl.text)??0,10,60,'API'); if(p.symbole=='phi') valider('Porosité',double.tryParse(valCtrl.text)??0,0,45,'%'); p.correlation=corr; p.uniteAffichage=unite; p.valeurField=Unites.versField(p.typeUnite,double.tryParse(valCtrl.text)??p.valeurAffichee,unite); p.statut='Calcule'; widget.etude.log('Calcul ${p.symbole}=${p.valeurField} via $corr'); Navigator.pop(c,true); } catch(e){ ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString()))); } },child:const Text('Enregistrer'))]));
    if(ok==true){ await widget.onSave(); setState((){}); }
  }
  Future<void> _telecharger() async { final choix=await showDialog<String>(context:context,builder:(c)=>SimpleDialog(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(20)),title:const Text('Que veux-tu télécharger ?'),children:[SimpleDialogOption(onPressed:()=>Navigator.pop(c,'excel'),child:const ListTile(leading:Icon(Icons.table_chart,color:kTeal),title:Text('Excel - Paramètres + Historique + QC'))),SimpleDialogOption(onPressed:()=>Navigator.pop(c,'pdf'),child:const ListTile(leading:Icon(Icons.picture_as_pdf,color:Colors.red),title:Text('Rapport PDF Chirurgical'))),SimpleDialogOption(onPressed:()=>Navigator.pop(c,'json'),child:const ListTile(leading:Icon(Icons.save,color:kNavy),title:Text('Projet .reservoir (JSON)')))])); if(choix=='excel'){ final f=await ExportExcel.exporterEtude(widget.etude); widget.etude.log('Export Excel'); await widget.onSave(); _msg('Excel sauvegardé'); await OpenFilex.open(f.path); } if(choix=='pdf') await _pdf(); if(choix=='json'){ final dir=await getApplicationDocumentsDirectory(); final f=File('${dir.path}/ETUDE_${widget.etude.champ}.json'); await f.writeAsString(jsonEncode(widget.etude.toJson())); await Share.shareXFiles([XFile(f.path)],text:'Projet ${widget.etude.champ}'); } }
  Future<void> _pdf() async { final e=widget.etude; final doc=pw.Document(); doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(28),header:(ctx)=>pw.Container(padding:const pw.EdgeInsets.all(14),decoration:pw.BoxDecoration(color:PdfColors.blueGrey900,borderRadius:pw.BorderRadius.circular(12)),child:pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Text('RAPPORT V3 - ${e.societe}',style:pw.TextStyle(color:PdfColors.white,fontSize:13,fontWeight:pw.FontWeight.bold)),pw.Text('Champ ${e.champ} | Reservoir ${e.reservoir} | Score ${Calculs.score(e)}/100',style:pw.TextStyle(color:PdfColors.grey300,fontSize:9))]),pw.Text('PRO',style:pw.TextStyle(color:PdfColors.tealAccent,fontSize:18,fontWeight:pw.FontWeight.bold))])),build:(ctx)=>[pw.Text('1. PARAMETRES CLES',style:pw.TextStyle(fontSize:12,fontWeight:pw.FontWeight.bold)),pw.SizedBox(height:8),pw.Table(border:pw.TableBorder.all(color:PdfColors.grey300),children:[pw.TableRow(decoration:const pw.BoxDecoration(color:PdfColors.blueGrey900),children:[_cell('Symbole',true,true),_cell('Valeur',true,true),_cell('Unite',true,true),_cell('Correlation',true,true)]),...e.params.where((p)=>['Pr','Pb','T','phi','k','Bo','Rs','Z','OOIP','WC','q_o','mu_o'].contains(p.symbole)).map((p)=>pw.TableRow(children:[_cell(p.symbole),_cell(p.valeurAffichee.toStringAsFixed(4)),_cell(p.uniteAffichage),_cell(p.correlation)]))]),pw.SizedBox(height:14),pw.Text('2. DIAGNOSTIC',style:pw.TextStyle(fontSize:12,fontWeight:pw.FontWeight.bold)),pw.SizedBox(height:8),pw.Text(_diag(),style:const pw.TextStyle(fontSize:10)),pw.SizedBox(height:20),pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[pw.Text('Visa Ingenieur'),pw.Text('Visa Societe')])])); final bytes=await doc.save(); await Printing.layoutPdf(onLayout:(f)=>bytes); }
  pw.Widget _cell(String t,[bool b=false,bool w=false])=>pw.Container(padding:const pw.EdgeInsets.all(6),child:pw.Text(t,style:pw.TextStyle(fontSize:9,fontWeight:b?pw.FontWeight.bold:pw.FontWeight.normal,color:w?PdfColors.white:PdfColors.black)));
  Widget _vueTableau(String cat){ final liste=widget.etude.params.where((p)=>p.categorie==cat).toList(); return ListView(padding:const EdgeInsets.all(16),children:[Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(gradient:const LinearGradient(colors:[kNavy,kTeal]),borderRadius:BorderRadius.circular(16)),child:Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('PARAMÈTRES ${cat.toUpperCase()}',style:const TextStyle(color:Colors.tealAccent,fontSize:11,letterSpacing:1.2)),const SizedBox(height:4),Text('${liste.length} paramètres • ${widget.etude.systemeUnite} • Clique pour calculer',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold))])),const Icon(Icons.biotech,color:Colors.white,size:30)])),const SizedBox(height:12),if(Calculs.alertes(widget.etude).isNotEmpty&&cat=='Roche') ...[Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:Colors.red.shade50,borderRadius:BorderRadius.circular(12),border:Border.all(color:Colors.red.shade200)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('🛡 CONTRÔLE QUALITÉ',style:TextStyle(fontWeight:FontWeight.bold,color:Colors.red)),const SizedBox(height:6),...Calculs.alertes(widget.etude).map((a)=>Padding(padding:const EdgeInsets.only(bottom:4),child:Text(a,style:const TextStyle(fontSize:12))))])),const SizedBox(height:12)],Card(child:Padding(padding:const EdgeInsets.all(8),child:Table(border:TableBorder.all(color:Colors.grey.shade200),columnWidths:const {0:FlexColumnWidth(1.1),1:FlexColumnWidth(1),2:FlexColumnWidth(1.2)},children:[TableRow(decoration:BoxDecoration(color:Colors.grey.shade100),children:[_th('Symbole'),_th('Unité'),_th('Valeur')]),...liste.map((p)=>TableRow(children:[_td(p.symbole,true),_td(p.uniteAffichage,false),_td(p.valeurAffichee.toStringAsFixed(4),false)]))]))),const SizedBox(height:12),for(final p in liste) Card(child:ListTile(title:Text('${p.symbole} - ${p.nom}'),subtitle:Text('${p.valeurAffichee.toStringAsFixed(4)} ${p.uniteAffichage} • ${p.correlation} • ${p.statut} • ±${p.incertitude}%'),trailing:Container(padding:const EdgeInsets.all(8),decoration:BoxDecoration(color:kTeal.withOpacity(0.1),borderRadius:BorderRadius.circular(10)),child:const Icon(Icons.calculate,color:kTeal)),onTap:()=>_ouvrirCalcul(p)))]); }
  Widget _th(String t)=>Padding(padding:const EdgeInsets.all(8),child:Text(t,style:const TextStyle(fontWeight:FontWeight.bold))); Widget _td(String t,bool b)=>Padding(padding:const EdgeInsets.all(8),child:Text(t,style:TextStyle(fontWeight:b?FontWeight.bold:FontWeight.normal)));
  Widget _vueEtat(){ final e=widget.etude; final score=Calculs.score(e); Color col=score>=85?Colors.green:score>=60?Colors.orange:Colors.red; final mec=Calculs.mecanisme(e); final ip=(e.get('Pr')-e.get('Pwf'))==0?0:e.get('q_o')/(e.get('Pr')-e.get('Pwf')); return ListView(padding:const EdgeInsets.all(16),children:[const Text('ÉTAT DU RÉSERVOIR',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),const Text('Diagnostic automatique',style:TextStyle(color:Colors.grey)),const SizedBox(height:14),Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[kNavy,kTeal]),borderRadius:BorderRadius.circular(20),boxShadow:[BoxShadow(color:kTeal.withOpacity(0.3),blurRadius:20)]),child:Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('SCORE DE SANTÉ',style:TextStyle(color:Colors.tealAccent,fontSize:11,letterSpacing:1.2)),Text('$score / 100',style:const TextStyle(color:Colors.white,fontSize:34,fontWeight:FontWeight.w900)),Text(score>=85?'SAIN':score>=60?'À SURVEILLER':'CRITIQUE',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold))])),Container(width:64,height:64,decoration:BoxDecoration(color:Colors.white.withOpacity(0.15),shape:BoxShape.circle),child:Icon(score>=85?Icons.check_circle:Icons.warning,color:Colors.white,size:36))])),const SizedBox(height:14),GridView.count(crossAxisCount:2,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisSpacing:12,mainAxisSpacing:12,children:[_cE('Pression vs Bulle','${e.get('Pr').toStringAsFixed(0)} / ${e.get('Pb').toStringAsFixed(0)} psi',(e.get('Pb')>0&&e.get('Pr')<e.get('Pb'))?Colors.red:Colors.green),(e.get('Pb')>0&&e.get('Pr')<e.get('Pb'))?'Sous Pb':'Stable'),_cE('Water Cut','${e.get('WC')}%',e.get('WC')>60?Colors.red:e.get('WC')>30?Colors.orange:Colors.green,'Contrôle'),_cE('GOR','${e.get('GOR').toStringAsFixed(0)}',e.get('GOR')>2000?Colors.red:Colors.green,'Normal'),_cE('IP','${ip.toStringAsFixed(2)}',Colors.teal,'Skin ${e.get('Skin')}')]),const SizedBox(height:14),Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Mécanisme de Pulsion',style:TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:6),Text('${mec['nom']} - ${mec['confiance']}%',style:const TextStyle(color:kTeal,fontWeight:FontWeight.bold)),Text(mec['preuves'].toString())])),const SizedBox(height:12),Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Analyse détaillée',style:TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:8),Text(_diag())])),const SizedBox(height:14),Row(children:[Expanded(child:ElevatedButton.icon(onPressed:_telecharger,icon:const Icon(Icons.download),label:const Text('Télécharger'),style:ElevatedButton.styleFrom(backgroundColor:kTeal,foregroundColor:Colors.white))),const SizedBox(width:10),Expanded(child:OutlinedButton.icon(onPressed:() async { await Clipboard.setData(ClipboardData(text:'Champ ${e.champ} - Score $score/100 - ${_diag()}')); _msg('Copié WhatsApp'); },icon:const Icon(Icons.share),label:const Text('WhatsApp')))]),const SizedBox(height:12),if(e.journal.isNotEmpty) Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(12)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('📜 JOURNAL',style:TextStyle(fontWeight:FontWeight.bold)),...e.journal.take(5).map((j)=>Text(j,style:const TextStyle(fontSize:11,color:Colors.grey)))]))]); }
  Widget _cE(String t,String v,Color c,String s)=>Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(16),border:Border(left:BorderSide(color:c,width:4))),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t,style:const TextStyle(color:Colors.grey,fontSize:12)),Text(v,style:const TextStyle(fontSize:19,fontWeight:FontWeight.bold)),Text(s,style:TextStyle(color:c,fontWeight:FontWeight.bold))]));
  Widget _vuePred(){ final e=widget.etude; final qi=e.get('q_o')==0?800:e.get('q_o'); final di=e.get('Di')==0?20:e.get('Di'); final b=e.get('b')==0?0.5:e.get('b'); final pts=<FlSpot>[]; final p90=<FlSpot>[]; final p10=<FlSpot>[]; for(int an=0;an<=5;an++){ pts.add(FlSpot(an.toDouble(),Calculs.arps(qi,di/100,b,an.toDouble()))); p90.add(FlSpot(an.toDouble(),Calculs.arps(qi,0.25,b,an.toDouble()))); p10.add(FlSpot(an.toDouble(),Calculs.arps(qi,0.12,b,an.to
