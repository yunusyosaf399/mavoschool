/// Public contact details supplied by the school administrator.
abstract final class SchoolPrintIdentity {
  static const name='The Suffah High School';
  static const address='Sakhra, Swat, Pakistan';
  static const phones='0346 4071707 | 0347 9682935';
  static const email='thesuffahhighschool9@gmail.com';
}

class RegisteredPrintIdentity {
  const RegisteredPrintIdentity({required this.name,this.address='',this.phones='',this.email=''});
  final String name,address,phones,email;
  factory RegisteredPrintIdentity.fromData(Map<String,dynamic> data){
    String value(String k)=>(data[k] is String?data[k] as String:'').trim();
    final name=value('name');
    if(name.isEmpty)throw StateError('Registered school identity is unavailable.');
    return RegisteredPrintIdentity(name:name,address:value('address'),phones:value('phones').isEmpty?value('phone'):value('phones'),email:value('email'));
  }
}
