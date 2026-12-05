/// MacCMS 通用源預置站源（內置模組 maccms-*，見
/// native/core/bundled/maccms-*）。影視庫分頁只顯示呢批站源；
/// 用戶自訂新增 API 地址暫未開放（先睇效果）。
///
/// 預置地址由伺服器管理（GET /maccms/sources，見
/// StoreGate.fetchMacCmsSources）：伺服器清單按 id 覆蓋模組嘅
/// apiUrl 設定，呢度嘅 id 清單只決定邊啲站源入影視庫分頁。
const macCmsSourceIds = <String>[
  'maccms-lzi',
  'maccms-ffzy',
  'maccms-bfzy',
  'maccms-jszy',
  'maccms-hnzy',
];

/// [LocalStore] 入面影視庫分頁自己嘅站源選擇鍵（同探索頁嘅
/// 全域 `source` 分開，兩個分頁互不干擾）。
const macCmsScopeKey = 'maccms';

/// 呢個站源係咪 MacCMS 通用源（贊助播放閘門用）。
bool isMacCmsSource(String sourceId) => macCmsSourceIds.contains(sourceId);
