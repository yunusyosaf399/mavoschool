import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/inventory_repository.dart';
import 'package:suffah_high_school/data/tenant_inventory_client.dart';

void main() {
  test('tenant product map retains original product fields', () {
    final product=InventoryItem.fromMap('ST-1',{'name':'Book','department':'stationery','category':'books',
      'classLevel':'5','stockQty':4,'priceMinor':25000,'active':true,'archived':false});
    expect(product.id,'ST-1');
    expect(product.department,'stationery');
    expect(product.category,'books');
    expect(product.classLevel,'5');
    expect(product.canSell,isTrue);
  });

  test('tenant seller uses scoped member route and rejects changed session', () async {
    String? uid='seller';
    var calls=0;
    final client=TenantInventoryClient(schoolId:'school-a',accountUid:'seller',role:'canteen_seller',
      currentUid:()=>uid,transport:(action,values,school)async{
        calls++;
        expect(action,'inventoryMember');
        expect(values['memberAction'],'inventoryListProducts');
        expect(values['memberRole'],'canteen_seller');
        expect(school,'school-a');
        return {'rows':<Map<String,dynamic>>[],'limited':false};
      });
    expect(await client.rows('inventoryListProducts'),isEmpty);
    uid='another-account';
    await expectLater(client.rows('inventoryListProducts'),throwsStateError);
    expect(calls,1);
  });

  test('confirmed write publishes refresh and uncertain retry reuses request identifier', () async {
    final ids=<String>[];
    final client=TenantInventoryClient(schoolId:'school-a',accountUid:'owner',
      currentUid:()=>'owner',transport:(action,values,school)async{
        expect(action,'inventoryAdjustStock');
        ids.add(values['requestId'] as String);
        if(ids.length==1)throw StateError('Connection lost');
        return {'id':'ST-1'};
      });
    final refresh=client.changes.first;
    final values={'sku':'ST-1','delta':1,'reason':'correction','notes':''};
    await expectLater(client.write('inventoryAdjustStock',values),throwsStateError);
    await client.write('inventoryAdjustStock',values);
    await refresh;
    expect(ids[0],ids[1]);
    await client.write('inventoryAdjustStock',values);
    expect(ids[2],isNot(ids[1]));
  });

  test('PKR prices use integer minor units', () {
    expect(inventoryMoneyMinor('125'), 12500);
    expect(inventoryMoneyMinor('125.5'), 12550);
    expect(inventoryMoneyMinor('0.01'), 1);
    expect(inventoryMoneyMinor(' 999.99 '), 99999);
    expect(inventoryRupees(12550), 'Rs 125.50');
  });

  test('invalid prices cannot be silently rounded', () {
    for (final input in ['-3', '12.345', 'abc', '1,000', '', '1e10']) {
      expect(() => inventoryMoneyMinor(input), throwsFormatException,
        reason: 'Rejected invalid input: $input');
    }
  });

  test('sale availability uses active flag and stock', () {
    const item = InventoryItem(
      id: 'SNACK001', name: 'Chips', department: 'canteen',
      unit: 'packet', priceMinor: 10000, stockQty: 3,
      reorderPoint: 4, active: true, description: '',
    );
    expect(item.canSell, isTrue);
    expect(item.isLowStock, isTrue);
  });
}
