class Timestamp {
  final int millisecondsSinceEpoch;
  const Timestamp(this.millisecondsSinceEpoch);
}
class FirebaseException implements Exception { final String code; FirebaseException(this.code); }
class DocumentSnapshot<T> {
  final String id;final T _data;
  DocumentSnapshot(this.id,this._data);
  T data()=>_data;
}
class QuerySnapshot<T> {final List<DocumentSnapshot<T>> docs;QuerySnapshot(this.docs);}
class CollectionReference<T> {
  final List<DocumentSnapshot<T>> rows;
  CollectionReference(this.rows);
  Future<QuerySnapshot<T>> get() async=>QuerySnapshot(rows);
  DocumentReference<T> doc(String id)=>DocumentReference<T>(id);
}
class DocumentReference<T> {
  final String id;DocumentReference(this.id);
  Future<DocumentSnapshot<T>> get() async=>DocumentSnapshot(id,({'settings':{'lazy_allow_savings_fallback':FixtureAccounts.fallback}} as T));
}
class FirebaseFirestore {
  static final instance=FirebaseFirestore();
  CollectionReference<Map<String,dynamic>> collection(String name)=>FixtureAccounts.collection;
}
class FixtureAccounts {
  static List<DocumentSnapshot<Map<String,dynamic>>> rows=[];
  static bool fallback=false;
  static String origin='standalone';
  static List<String> deleted=[];
  static List<Map<String,dynamic>> replaced=[];
  static CollectionReference<Map<String,dynamic>> get collection=>CollectionReference(rows);
}
class ShortcutStubModel {
  final String id,type;final bool useDefaultAccount;final String? defaultAccountId;
  ShortcutStubModel(this.id,this.type,this.useDefaultAccount,this.defaultAccountId);
}
class ShortcutStub {
  static List<ShortcutStubModel> rows=[];
  static List<Map<String,dynamic>> updates=[];
  Future<List<ShortcutStubModel>> getShortcutsOnce() async=>rows;
  Future<void> batchUpdateShortcuts(List<Map<String,dynamic>> data) async{updates=data;}
}
class AuthStub {
  Future<Map<String,dynamic>> getUserSettings(String uid) async=>{'app_mode_origin':FixtureAccounts.origin};
}