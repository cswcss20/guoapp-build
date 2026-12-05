import 'local_store.dart';

/// MacCMS 通用源（影視庫）：伺服器管理嘅站源，唔係模組。核心按
/// 伺服器清單（GET /maccms/sources）動態註冊，Dart 側清單存喺
/// [LocalStore.macCmsServerSources] 快取；未攞過清單時用內置預設
/// 五源（同核心預設一致，id 同舊內置模組時期相同，追劇/歷史
/// 記錄照常對應）。
const macCmsDefaultSourceIds = <String>[
  'maccms-lzi',
  'maccms-ffzy',
  'maccms-bfzy',
  'maccms-jszy',
  'maccms-hnzy',
];

/// [LocalStore] 入面影視庫分頁自己嘅站源選擇鍵（同探索頁嘅
/// 全域 `source` 分開，兩個分頁互不干擾）。
const macCmsScopeKey = 'maccms';

/// 現行 MacCMS 站源 id 清單（伺服器快取優先，冇快取用預設）。
List<String> macCmsSourceIds(LocalStore store) {
  final ids = <String>[
    for (final source in store.macCmsServerSources)
      if ((source['id'] as String? ?? '').isNotEmpty) source['id'] as String,
  ];
  return ids.isEmpty ? macCmsDefaultSourceIds : ids;
}

/// 呢個站源係咪 MacCMS 通用源（贊助播放閘門用）。
bool isMacCmsSource(LocalStore store, String sourceId) =>
    macCmsSourceIds(store).contains(sourceId);
