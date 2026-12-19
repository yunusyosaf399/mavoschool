import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Public legal information must remain accessible without a school account.
/// No account identifiers, tokens or form values are attached to these URLs.
abstract final class SchoolLegalUrls {
  static const privacy='https://www.suffahhighschool.ifree.page/privacy.html';
  static const deletion='https://www.suffahhighschool.ifree.page/delete-data.html';
}

Future<void> openSchoolLegalPage(BuildContext context,String url)async{
  try{
    if(await launchUrl(Uri.parse(url),mode:LaunchMode.externalApplication))return;
  }catch(_){
    // The URL can still be copied manually when no browser is available.
  }
  if(!context.mounted)return;
  await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
    title:const Text('Open in your browser'),
    content:SelectableText(url),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
  ));
}

class SchoolLegalLinks extends StatelessWidget {
  const SchoolLegalLinks({super.key});
  @override Widget build(BuildContext context)=>Wrap(
    alignment:WrapAlignment.center,
    spacing:8,
    children:[
      TextButton(key:const Key('school_privacy_policy_link'),
        onPressed:()=>openSchoolLegalPage(context,SchoolLegalUrls.privacy),
        child:const Text('Privacy Policy',textAlign:TextAlign.center)),
      TextButton(key:const Key('school_data_deletion_link'),
        onPressed:()=>openSchoolLegalPage(context,SchoolLegalUrls.deletion),
        child:const Text('Account & Data Deletion',textAlign:TextAlign.center)),
    ],
  );
}
