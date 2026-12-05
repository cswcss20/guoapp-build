/// MacCMS 通用源預置站源（內置模組 maccms-*，見
/// native/core/bundled/maccms-*）。MacCMS 分頁只顯示呢批站源；
/// 用戶自訂新增 API 地址暫未開放（先睇效果）。
const macCmsSourceIds = <String>[
  'maccms-lzi',
  'maccms-ffzy',
  'maccms-bfzy',
  'maccms-jszy',
  'maccms-hnzy',
];

/// [LocalStore] 入面 MacCMS 分頁自己嘅站源選擇鍵（同探索頁嘅
/// 全域 `source` 分開，兩個分頁互不干擾）。
const macCmsScopeKey = 'maccms';
