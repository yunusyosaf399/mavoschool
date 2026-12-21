import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'school_settings_page.dart';
import 'school_legal_links.dart';
import '../data/login_preferences.dart';

class SignInPage extends StatefulWidget {
  const SignInPage({super.key});

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _hidden = true;
  bool _remember = true;
  bool _preferencesReady = false;
  LoginPreferences? _preferences;

  @override
  void initState(){super.initState();_loadPreferences();}
  Future<void> _loadPreferences()async{
    try{
      final prefs=await LoginPreferences.load();
      if(!mounted)return;
      setState((){_preferences=prefs;_remember=prefs.remember;_email.text=prefs.email;_preferencesReady=true;});
    }catch(_){if(mounted)setState(()=>_message='Cannot load login preferences. Restart the app and retry.');}
  }
  String? _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn({bool register = false}) async {
    if (!_preferencesReady || !_formKey.currentState!.validate() || _busy) return;
    final email=_email.text.trim();
    final password=_password.text;
    final prefs=_preferences!;
    setState(() { _busy = true; _message = null; });
    try {
      await prefs.setChoice(_remember);
      if (register) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(email:email,password:password);
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(email:email,password:password);
      }
      // A failure to remember the email must not turn a successful login
      // into an apparent authentication failure.
      try{await prefs.saveEmail(email);}catch(_){}
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = switch (error.code) {
          'invalid-email' => 'Enter a valid email address.',
          'invalid-credential' || 'wrong-password' || 'user-not-found' =>
            'The email or password is incorrect.',
          'too-many-requests' => 'Too many attempts. Try again later.',
          'network-request-failed' => 'Check your internet connection.',
          _ => 'Sign-in failed. Please try again.',
        };
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Unable to sign in right now.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _message = 'Enter your email first to reset your password.');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) setState(() => _message = 'If this account exists, a reset email will arrive shortly.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not request a password reset. Try again.');
    }
  }


  // The old background contains a decorative, non-school logo and baked-in
  // titles. Reuse its illustration only and render the real branding as
  // Flutter widgets, so it remains sharp and responsive.
  Widget _illustration({required double height,bool footer=false})=>SizedBox(
    height:height,width:double.infinity,
    child:ClipRect(child:OverflowBox(
      alignment:footer?Alignment.bottomCenter:Alignment.topCenter,
      minHeight:height/(footer ? .105 : .23),maxHeight:height/(footer ? .105 : .23),
      child:Image.asset('assets/screens/login/mobile.png',fit:BoxFit.fill,
        excludeFromSemantics:true),
    )),
  );

  Widget _branding({required bool wide})=>Column(mainAxisSize:MainAxisSize.min,children:[
    Container(width:wide?92:84,height:wide?92:84,padding:const EdgeInsets.all(9),
      decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(20),
        boxShadow:const [BoxShadow(color:Color(0x220F123A),blurRadius:15,offset:Offset(0,5))]),
      child:Image.asset('assets/icon/app_icon.png',fit:BoxFit.contain,semanticLabel:'MavoSchool logo')),
    const SizedBox(height:12),
    Text('MavoSchool',textAlign:TextAlign.center,style:TextStyle(
      fontSize:wide?30:26,fontWeight:FontWeight.w800,color:const Color(0xFF21194F))),
    const SizedBox(height:3),
    const Text('School Management System',textAlign:TextAlign.center,style:TextStyle(fontSize:15,color:Color(0xFF68647D))),
    const SizedBox(height:12),
    Container(width:48,height:3,decoration:BoxDecoration(color:const Color(0xFF7138D0),borderRadius:BorderRadius.circular(4))),
  ]);

  Widget _form(BuildContext context,{required bool wide})=>Theme(
    data:ThemeData.light().copyWith(colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xFF6325A6)),
      inputDecorationTheme:InputDecorationTheme(
        filled:true,fillColor:Colors.white.withValues(alpha:.85),
        border:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:const BorderSide(color:Color(0xFFDAD6E6))),
        enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:const BorderSide(color:Color(0xFFDAD6E6))),
        contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:14))),
    child:AutofillGroup(child:Form(key:_formKey,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text('Welcome Back',style:TextStyle(color:const Color(0xFF21194F),fontSize:wide?27:23,fontWeight:FontWeight.w800)),
      const SizedBox(height:4),
      const Text('Sign in to access your account',style:TextStyle(color:Color(0xFF68647D),fontSize:13)),
      const SizedBox(height:16),
      TextFormField(controller:_email,enabled:!_busy&&_preferencesReady,
        keyboardType:TextInputType.emailAddress,autofillHints:const [AutofillHints.email],
        textInputAction:TextInputAction.next,
        decoration:const InputDecoration(labelText:'Email address',prefixIcon:Icon(Icons.mail_outline_rounded)),
        validator:(value)=>value==null||!value.trim().contains('@')?'Enter your email address':null),
      const SizedBox(height:12),
      TextFormField(controller:_password,enabled:!_busy&&_preferencesReady,obscureText:_hidden,
        autofillHints:const [AutofillHints.password],textInputAction:TextInputAction.done,onFieldSubmitted:(_)=>_signIn(),
        decoration:InputDecoration(labelText:'Password',prefixIcon:const Icon(Icons.lock_outline_rounded),
          suffixIcon:IconButton(tooltip:_hidden?'Show password':'Hide password',
            icon:Icon(_hidden?Icons.visibility_outlined:Icons.visibility_off_outlined),onPressed:()=>setState(()=>_hidden=!_hidden))),
        validator:(value)=>value==null||value.isEmpty?'Enter your password':null),
      LayoutBuilder(builder:(context,constraints){
        final remember=Row(mainAxisSize:MainAxisSize.min,children:[
          Checkbox(value:_remember,onChanged:_busy||!_preferencesReady?null:(v)=>setState(()=>_remember=v??false)),
          Flexible(child:GestureDetector(onTap:_busy||!_preferencesReady?null:()=>setState(()=>_remember=!_remember),
            child:const Text('Remember me',style:TextStyle(fontSize:13)))),
        ]);
        final reset=TextButton(onPressed:_busy||!_preferencesReady?null:_resetPassword,child:const Text('Forgot password?',style:TextStyle(fontSize:13)));
        return constraints.maxWidth>=320?Row(children:[Expanded(child:remember),reset]):Column(crossAxisAlignment:CrossAxisAlignment.start,children:[remember,reset]);
      }),
      const Text('Keep me signed in on this device. Uncheck on shared devices.',style:TextStyle(fontSize:11,color:Color(0xFF68647D))),
      const SizedBox(height:12),
      if(_message!=null)...[
        Semantics(liveRegion:true,child:Container(padding:const EdgeInsets.all(10),
          decoration:BoxDecoration(color:const Color(0xFFECE5F7),borderRadius:BorderRadius.circular(10)),
          child:Text(_message!,style:const TextStyle(fontSize:12)))),
        const SizedBox(height:10),
      ],
      FilledButton(onPressed:_busy||!_preferencesReady?null:()=>_signIn(),
        style:FilledButton.styleFrom(backgroundColor:const Color(0xFF6325A6),foregroundColor:Colors.white,
          minimumSize:const Size(0,46),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(13))),
        child:_busy?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):
          const Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.login_rounded,size:20),SizedBox(width:8),Text('Sign In')])),
      const SizedBox(height:4),
      TextButton(onPressed: _busy || !_preferencesReady ? null : () => _signIn(register: true), child: const Text('Create school account')),
      const SchoolLegalLinks(),
    ]))),
  );

  @override
  Widget build(BuildContext context)=>Scaffold(
    backgroundColor:const Color(0xFFF7F5FC),
    body:SafeArea(child:LayoutBuilder(builder:(context,constraints){
      final wide=constraints.maxWidth>=800;
      final height=constraints.maxHeight;
      if(wide)return Row(children:[
        Expanded(child:Column(children:[
          Expanded(child:ClipRect(child:FittedBox(fit:BoxFit.cover,child:SizedBox(width:420,height:280,child:_illustration(height:280))))),
          _illustration(height:76,footer:true),
        ])),
        Expanded(child:Stack(children:[
          Positioned.fill(child:SingleChildScrollView(child:ConstrainedBox(
            constraints:BoxConstraints(minHeight:height),child:Center(child:ConstrainedBox(
              constraints:const BoxConstraints(maxWidth:470),
              child:Padding(padding:const EdgeInsets.fromLTRB(30,58,30,30),child:Column(mainAxisSize:MainAxisSize.min,children:[
                _branding(wide:true),const SizedBox(height:28),_form(context,wide:true),
              ]))))))),
          const Positioned(top:8,right:8,child:Material(color:Colors.white,shape:CircleBorder(),child:SchoolSettingsButton())),
        ])),
      ]);
      final hero=(constraints.maxWidth*.49).clamp(150.0,265.0).toDouble();
      return SingleChildScrollView(child:ConstrainedBox(constraints:BoxConstraints(minHeight:height),child:Column(children:[
        Stack(clipBehavior:Clip.none,children:[
          _illustration(height:hero),
          const Positioned(top:8,right:8,child:Material(color:Colors.white,shape:CircleBorder(),child:SchoolSettingsButton())),
        ]),
        Transform.translate(offset:const Offset(0,-24),child:Padding(padding:const EdgeInsets.symmetric(horizontal:18),child:_branding(wide:false))),
        Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:480),child:Padding(
          padding:const EdgeInsets.fromLTRB(24,0,24,16),child:_form(context,wide:false)))),
        _illustration(height:68,footer:true),
      ])));
    })),
  );
}
