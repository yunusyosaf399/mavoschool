import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cryptography/cryptography.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_user_service.dart';

const aiProviders = <String,String>{
  'gemini':'Google Gemini','openai':'OpenAI','openrouter':'OpenRouter',
  'groq':'Groq','mistral':'Mistral AI','deepseek':'DeepSeek',
};
const aiDefaultModels = <String,String>{
  'gemini':'gemini-3.5-flash-lite','openai':'gpt-5.6-luna',
  'openrouter':'','groq':'qwen/qwen3.8-27b',
  'mistral':'mistral-small-latest','deepseek':'deepseek-flash',
};
const aiKeyLinks = <String,String>{
  'gemini':'https://aistudio.google.com/api-keys',
  'openai':'https://platform.openai.com/api-keys',
  'openrouter':'https://openrouter.ai/keys','groq':'https://console.groq.com/keys',
  'mistral':'https://console.mistral.ai/','deepseek':'https://platform.deepseek.com/',
};
const aiFreeGeminiModels = {'gemini-3.5-flash-lite','gemini-3.1-flash-lite','gemini-3.8-flash','gemini-3.6-flash'};

class AiProviderConfig {
  const AiProviderConfig({required this.provider,required this.key,required this.model,
    this.enabled=true,this.freeAccount=false});
  final String provider,key,model;
  final bool enabled,freeAccount;
  bool get eligibleForFree => freeAccount && (
    (provider=='gemini' && aiFreeGeminiModels.contains(model)) ||
    (provider=='openrouter' && model.endsWith(':free')) ||
    provider=='groq');
  Map<String,dynamic> toJson()=>{'key':key,'model':model,'enabled':enabled,'freeAccount':freeAccount};
  factory AiProviderConfig.fromJson(String provider,Map<String,dynamic> json)=>AiProviderConfig(
    provider:provider,key:json['key'] as String,model:json['model'] as String,
    enabled:json['enabled']==true,freeAccount:json['freeAccount']==true);
  void validate(){
    if(!aiProviders.containsKey(provider)||key.isEmpty||key.length>512||RegExp(r'\s').hasMatch(key)){
      throw const FormatException('Enter a valid provider API key.');
    }
    if(!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$').hasMatch(model)||
      (provider=='gemini'&&!model.startsWith('gemini-'))){
      throw const FormatException('Choose a valid generation model ID.');
    }
  }
}

class AiVaultData {
  const AiVaultData({this.primary='gemini',this.freeOnly=true,this.fallback=false,this.providers=const {}});
  final String primary;
  final bool freeOnly,fallback;
  final Map<String,AiProviderConfig> providers;
  Map<String,dynamic> toJson()=>{'primary':primary,'freeOnly':freeOnly,'fallback':fallback,
    'providers':providers.map((id,c)=>MapEntry(id,c.toJson()))};
  factory AiVaultData.fromJson(Map<String,dynamic> json){
    final raw=json['providers'] as Map<String,dynamic>;
    final p=<String,AiProviderConfig>{};
    for(final entry in raw.entries){
      final c=AiProviderConfig.fromJson(entry.key,Map<String,dynamic>.from(entry.value as Map));
      c.validate();p[entry.key]=c;
    }
    return AiVaultData(primary:aiProviders.containsKey(json['primary'])?json['primary'] as String:'gemini',
      freeOnly:json['freeOnly']!=false,fallback:json['fallback']==true,providers:Map.unmodifiable(p));
  }
  String? blockedReason(String id){
    final config=providers[id];
    if(config==null)return 'No API key and model saved';
    if(!config.enabled)return 'Disabled in Settings';
    if(!freeOnly)return null;
    if(!['gemini','groq','openrouter'].contains(id))return 'Paid-capable provider; free-only mode is on';
    if(id=='openrouter'&&!config.model.endsWith(':free'))return 'Select an OpenRouter model ending in :free';
    if(id=='gemini'&&!aiFreeGeminiModels.contains(config.model))return 'Model not in the current free-tier allowlist';
    if(!config.freeAccount)return 'Free/unbilled account confirmation missing';
    return null;
  }
  List<AiProviderConfig> get configured=>[
    for(final id in aiProviders.keys)if(providers[id]!=null)providers[id]!,
  ];
  List<AiProviderConfig> candidates([String? requested]){
    final ids=<String>{requested??primary,...aiProviders.keys};
    return [for(final id in ids)
      if(blockedReason(id)==null)
        providers[id]!];
  }
}

class AiVaultCrypto {
  static final _aes=AesGcm.with256bits();
  static final _kdf=Pbkdf2.hmacSha256(iterations:600000,bits:256);
  static List<int> randomSalt()=>List<int>.generate(16,(_)=>Random.secure().nextInt(256));
  static Future<SecretKey> derive(String password,List<int> salt)=>_kdf.deriveKeyFromPassword(password:password,nonce:salt);
  static Future<Map<String,dynamic>> seal(AiVaultData data,SecretKey key,List<int> salt)async{
    final box=await _aes.encrypt(utf8.encode(jsonEncode(data.toJson())),secretKey:key);
    return {'version':1,'salt':base64Encode(salt),'nonce':base64Encode(box.nonce),
      'ciphertext':base64Encode(box.cipherText),'mac':base64Encode(box.mac.bytes)};
  }
  static Future<AiVaultData> open(Map<String,dynamic> record,SecretKey key)async{
    if(record['version']!=1)throw const FormatException('Unsupported vault version.');
    final box=SecretBox(base64Decode(record['ciphertext'] as String),
      nonce:base64Decode(record['nonce'] as String),mac:Mac(base64Decode(record['mac'] as String)));
    final plain=await _aes.decrypt(box,secretKey:key);
    return AiVaultData.fromJson(jsonDecode(utf8.decode(plain)) as Map<String,dynamic>);
  }
}

/// Cloud ciphertext only. Unlocked credentials and the derived key live in RAM
/// and are discarded on sign-out, account switch or explicit lock.
class AiVault {
  AiVault._();
  static final instance=AiVault._();
  SecretKey? _secret;
  List<int>? _salt;
  AiVaultData? _data;
  int _revision=0,_epoch=0;
  StreamSubscription<User?>? _auth;
  static bool get owner=>FirebaseAuth.instance.currentUser?.uid==schoolOwnerUid;
  static void requireOwner(){if(!owner)throw StateError('School owner access required.');}
  DocumentReference<Map<String,dynamic>> get _doc=>FirebaseFirestore.instance.collection('ai_credentials').doc('vault');
  int get sessionEpoch=>_epoch;
  bool get unlocked=>owner&&_data!=null&&_secret!=null;
  AiVaultData get data {
    requireOwner();
    if(!unlocked)throw StateError('Unlock the AI vault in Settings → AI configuration first.');
    return _data!;
  }
  void lock(){_epoch++;_secret=null;_salt=null;_data=null;_revision=0;}
  void _watch(){_auth??=FirebaseAuth.instance.authStateChanges().listen((user){if(user?.uid!=schoolOwnerUid)lock();});}
  void _check(int epoch){requireOwner();if(epoch!=_epoch)throw StateError('AI vault was locked.');}
  Future<bool> exists() async {
    requireOwner();final snap=await _doc.get(const GetOptions(source:Source.server));requireOwner();return snap.exists;
  }
  Future<void> unlock(String password)async{
    requireOwner();_watch();lock();final epoch=_epoch;
    if(password.length<12)throw const FormatException('Use a vault passphrase of at least 12 characters.');
    final snap=await _doc.get(const GetOptions(source:Source.server));_check(epoch);
    final record=snap.data();
    final salt=record==null?AiVaultCrypto.randomSalt():base64Decode(record['salt'] as String);
    final secret=await AiVaultCrypto.derive(password,salt);_check(epoch);
    final data=record==null?const AiVaultData():await AiVaultCrypto.open(record,secret);_check(epoch);
    _secret=secret;_salt=salt;_data=data;_revision=record?['revision'] as int? ?? 0;
  }
  Future<void> save(AiVaultData next)async{
    requireOwner();if(!unlocked)throw StateError('Unlock the vault first.');
    final epoch=_epoch,revision=_revision;
    for(final config in next.providers.values){config.validate();}
    final record=await AiVaultCrypto.seal(next,_secret!,_salt!);_check(epoch);
    await FirebaseFirestore.instance.runTransaction((tx)async{
      final snap=await tx.get(_doc);_check(epoch);
      if((snap.data()?['revision']??0)!=revision)throw StateError('Configuration changed on another device. Lock and unlock to refresh.');
      tx.set(_doc,{...record,'revision':revision+1,'updatedAt':FieldValue.serverTimestamp()});
    });
    _check(epoch);_revision=revision+1;_data=next;
  }
  Future<void> recordUsage(String provider,String model,bool success)async{
    if(!owner)return;
    try{
      await FirebaseFirestore.instance.collection('ai_usage').add({
        'provider':provider,'model':model,'success':success,'createdAt':FieldValue.serverTimestamp(),
      });
    }catch(_){/* Usage telemetry never blocks the syllabus result. */}
  }
  Future<List<Map<String,dynamic>>> recentUsage()async{
    requireOwner();
    final rows=await FirebaseFirestore.instance.collection('ai_usage').orderBy('createdAt',descending:true).limit(100).get(const GetOptions(source:Source.server));
    requireOwner();return rows.docs.map((d)=>d.data()).toList();
  }
}
