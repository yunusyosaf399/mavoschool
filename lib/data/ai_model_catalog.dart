import 'dart:convert';
import 'package:http/http.dart' as http;
import 'ai_vault.dart';

const _modelEndpoints={
  'gemini':'https://generativelanguage.googleapis.com/v1beta/models?pageSize=100',
  'openai':'https://api.openai.com/v1/models',
  'openrouter':'https://openrouter.ai/api/v1/models',
  'groq':'https://api.groq.com/openai/v1/models',
  'mistral':'https://api.mistral.ai/v1/models',
  'deepseek':'https://api.deepseek.com/models',
};

/// Model listing does not send textbook content or invoke paid inference.
Future<List<String>> refreshAiModels(String provider,String key,{bool freeOnly=false})async{
  AiVault.requireOwner();
  final endpoint=_modelEndpoints[provider];
  if(endpoint==null||key.trim().isEmpty||key.length>512||RegExp(r'\s').hasMatch(key)){
    throw const FormatException('Enter the provider API key first.');
  }
  final client=http.Client();
  Future<Map<String,dynamic>> get(String url)async{
    final req=http.Request('GET',Uri.parse(url))..followRedirects=false..headers.addAll(
      provider=='gemini'?{'x-goog-api-key':key}:{'Authorization':'Bearer '+key});
    final res=await (()async=>http.Response.fromStream(await client.send(req)))().timeout(const Duration(seconds:30));
    AiVault.requireOwner();
    if(res.statusCode!=200)throw StateError('Provider catalog request failed (HTTP '+res.statusCode.toString()+').');
    return jsonDecode(res.body) as Map<String,dynamic>;
  }
  try{
    if(provider=='openrouter')await get('https://openrouter.ai/api/v1/key');
    final result=await get(endpoint);
    final models=<String>{};
    for(final row in ((result[provider=='gemini'?'models':'data']) as List? ?? [])){
      if(row is! Map)continue;
      final raw=row[provider=='gemini'?'name':'id'];
      if(raw is! String)continue;
      final id=raw.replaceFirst(RegExp(r'^models/'),'');
      if(provider=='gemini'&&(!(row['supportedGenerationMethods'] as List? ?? []).contains('generateContent')||!id.startsWith('gemini-')))continue;
      if(provider=='openrouter'){
        final arch=row['architecture'];
        if(arch is Map&&arch['input_modalities'] is List&&!(arch['input_modalities'] as List).contains('file'))continue;
      }
      if(freeOnly&&provider=='gemini'&&!aiFreeGeminiModels.contains(id))continue;
      if(freeOnly&&provider=='openrouter'&&!id.endsWith(':free'))continue;
      models.add(id);
    }
    return models.toList()..sort();
  }finally{client.close();}
}
