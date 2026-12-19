/// Tracks screen leases and explicit download requests independently of
/// Firestore. A listener is eligible for idle disposal only when both end.
class SchoolListenerDemand {
  final _screens=<String,int>{};
  final _downloads=<String>{};

  bool hasDemand(String key)=>(_screens[key]??0)>0||_downloads.contains(key);
  bool downloading(String key)=>_downloads.contains(key);
  void acquire(String key)=>_screens[key]=(_screens[key]??0)+1;
  void release(String key){
    final remaining=(_screens[key]??0)-1;
    if(remaining<=0){_screens.remove(key);}else{_screens[key]=remaining;}
  }
  bool beginDownload(String key)=>_downloads.add(key);
  bool finishDownload(String key)=>_downloads.remove(key);
  void clear(){_screens.clear();_downloads.clear();}
}

bool schoolOnDemandCategory(String key)=>const {
  'Classes','Students','Staff','Examinations','Classwork',
  'My examinations','My classwork',
}.contains(key);
