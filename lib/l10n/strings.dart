import 'package:material_ui/material_ui.dart';

/// App strings in Hebrew (default) and English.
///
/// Kept as a plain Dart map rather than ARB + codegen: the app has a few
/// dozen strings and this keeps the build simple.
class S {
  const S._(this._lang);

  final String _lang;

  static const supportedLocales = [Locale('he'), Locale('en')];

  static S of(BuildContext context) =>
      S._(Localizations.localeOf(context).languageCode == 'en' ? 'en' : 'he');

  /// For code without a BuildContext (the Android Auto bridge).
  factory S.forCode(String code) => S._(code == 'en' ? 'en' : 'he');

  String get languageCode => _lang;

  String _t(String key) => (_lang == 'en' ? _en : _he)[key] ?? _he[key] ?? key;

  String get appTitle => _t('appTitle');
  String get allChannels => _t('allChannels');
  String get favorites => _t('favorites');
  String get continueWatching => _t('continueWatching');
  String get addedToFavorites => _t('addedToFavorites');
  String get removedFromFavorites => _t('removedFromFavorites');
  String get favoritesHint => _t('favoritesHint');
  String get pressBackAgain => _t('pressBackAgain');
  String get updateAvailable => _t('updateAvailable');
  String get download => _t('download');
  String get loadError => _t('loadError');
  String get retry => _t('retry');
  String get settings => _t('settings');
  String get language => _t('language');
  String get about => _t('about');
  String get version => _t('version');
  String get sourceCode => _t('sourceCode');
  String get privacyPolicy => _t('privacyPolicy');
  String get playbackError => _t('playbackError');
  String get playbackErrorDetails => _t('playbackErrorDetails');
  String get reportBroken => _t('reportBroken');
  String get back => _t('back');
  String get pictureInPicture => _t('pictureInPicture');
  String get nextChannel => _t('nextChannel');
  String get previousChannel => _t('previousChannel');
  String get playPause => _t('playPause');
  String get live => _t('live');
  String get disclaimer => _t('disclaimer');
  String get updateChannels => _t('updateChannels');
  String get updatingChannels => _t('updatingChannels');
  String get channelsUpdated => _t('channelsUpdated');
  String get channelsUpToDate => _t('channelsUpToDate');
  String get channelsUpdateFailed => _t('channelsUpdateFailed');
  String get updateChannelsHint => _t('updateChannelsHint');
  String get reportSending => _t('reportSending');
  String get reportSent => _t('reportSent');
  String get reportAutoSent => _t('reportAutoSent');
  String get reportFailed => _t('reportFailed');
  String get reportConsentTitle => _t('reportConsentTitle');
  String get reportConsentBody => _t('reportConsentBody');
  String get reportConsentYes => _t('reportConsentYes');
  String get reportConsentNo => _t('reportConsentNo');
  String get autoReport => _t('autoReport');
  String get autoReportHint => _t('autoReportHint');
  String get carChannels => _t('carChannels');
  String get carLoading => _t('carLoading');
  String get carParkedOnly => _t('carParkedOnly');
  String get carNoSpeed => _t('carNoSpeed');

  static const _he = {
    'appTitle': 'TVsrael',
    'allChannels': 'כל הערוצים',
    'favorites': 'מועדפים',
    'continueWatching': 'המשך צפייה',
    'addedToFavorites': 'נוסף למועדפים',
    'removedFromFavorites': 'הוסר מהמועדפים',
    'favoritesHint': 'לחיצה ארוכה על ערוץ מוסיפה אותו למועדפים',
    'pressBackAgain': 'לחצו שוב על חזור כדי לצאת',
    'updateAvailable': 'גרסה חדשה של TVsrael זמינה',
    'download': 'הורדה',
    'loadError': 'לא ניתן לטעון את רשימת הערוצים',
    'retry': 'נסו שוב',
    'settings': 'הגדרות',
    'language': 'שפה',
    'about': 'אודות',
    'version': 'גרסה',
    'sourceCode': 'קוד מקור ב-GitHub',
    'privacyPolicy': 'מדיניות פרטיות',
    'playbackError': 'הערוץ אינו זמין כרגע',
    'playbackErrorDetails': 'ניסינו את כל מקורות השידור ואף אחד מהם לא עבד.',
    'reportBroken': 'דיווח על תקלה',
    'back': 'חזרה',
    'pictureInPicture': 'תמונה בתוך תמונה',
    'nextChannel': 'הערוץ הבא',
    'previousChannel': 'הערוץ הקודם',
    'playPause': 'הפעלה/השהיה',
    'live': 'שידור חי',
    'updateChannels': 'עדכון רשימת הערוצים',
    'updatingChannels': 'מעדכן…',
    'channelsUpdated': 'רשימת הערוצים עודכנה',
    'channelsUpToDate': 'רשימת הערוצים כבר מעודכנת',
    'channelsUpdateFailed': 'לא ניתן לעדכן כרגע — נסו שוב מאוחר יותר',
    'updateChannelsHint': 'מוריד את כתובות השידור העדכניות',
    'reportSending': 'שולחים דיווח…',
    'reportSent': 'תודה! הדיווח התקבל ונטפל בזה',
    'reportAutoSent': 'דיווחנו על התקלה אוטומטית — נטפל בזה בהקדם',
    'reportFailed': 'לא הצלחנו לשלוח את הדיווח — נסו שוב',
    'reportConsentTitle': 'לדווח לנו כשערוץ לא עובד?',
    'reportConsentBody': 'כשערוץ לא מתנגן, האפליקציה תשלח לנו דיווח קצר ואנונימי (איזה ערוץ, גרסת האפליקציה וסוג המכשיר) כדי שנוכל לתקן אותו מהר. אפשר לשנות זאת בכל עת בהגדרות.',
    'reportConsentYes': 'כן, לדווח',
    'reportConsentNo': 'לא תודה',
    'autoReport': 'דיווח אוטומטי על תקלות',
    'autoReportHint': 'דיווח אנונימי כשערוץ לא מתנגן',
    'carChannels': 'ערוצים',
    'carLoading': 'טוען…',
    'carParkedOnly': 'הווידאו מוצג רק כשהרכב עומד. ממשיכים בשמע בלבד.',
    'carNoSpeed': 'אין נתוני מהירות מהרכב, לכן מושמע שמע בלבד.',
    'disclaimer':
        'TVsrael מציגה שידורים חיים שהגופים המשדרים מפרסמים באופן חופשי. '
            'כל הזכויות שמורות לבעליהן.',
  };

  static const _en = {
    'appTitle': 'TVsrael',
    'allChannels': 'All channels',
    'favorites': 'Favorites',
    'continueWatching': 'Continue watching',
    'addedToFavorites': 'Added to favorites',
    'removedFromFavorites': 'Removed from favorites',
    'favoritesHint': 'Long-press a channel to add it to favorites',
    'pressBackAgain': 'Press back again to exit',
    'updateAvailable': 'A new version of TVsrael is available',
    'download': 'Download',
    'loadError': 'Could not load the channel list',
    'retry': 'Retry',
    'settings': 'Settings',
    'language': 'Language',
    'about': 'About',
    'version': 'Version',
    'sourceCode': 'Source code on GitHub',
    'privacyPolicy': 'Privacy policy',
    'playbackError': 'This channel is unavailable right now',
    'playbackErrorDetails': 'We tried every stream source and none of them worked.',
    'reportBroken': 'Report a problem',
    'back': 'Back',
    'pictureInPicture': 'Picture-in-picture',
    'nextChannel': 'Next channel',
    'previousChannel': 'Previous channel',
    'playPause': 'Play/Pause',
    'live': 'LIVE',
    'updateChannels': 'Update channel list',
    'updatingChannels': 'Updating…',
    'channelsUpdated': 'Channel list updated',
    'channelsUpToDate': 'Channel list is already up to date',
    'channelsUpdateFailed': "Couldn't update right now — try again later",
    'updateChannelsHint': 'Downloads the latest stream addresses',
    'reportSending': 'Sending report…',
    'reportSent': 'Thanks! We got the report and are on it',
    'reportAutoSent': 'We\'ve reported this automatically — we\'re on it',
    'reportFailed': 'Couldn\'t send the report — try again',
    'reportConsentTitle': 'Tell us when a channel stops working?',
    'reportConsentBody': 'When a channel won\'t play, the app will send us a short anonymous report (which channel, app version and device type) so we can fix it quickly. You can change this any time in Settings.',
    'reportConsentYes': 'Yes, report',
    'reportConsentNo': 'No thanks',
    'autoReport': 'Report broken channels automatically',
    'autoReportHint': 'Anonymous report when a channel won\'t play',
    'carChannels': 'Channels',
    'carLoading': 'Loading…',
    'carParkedOnly': 'Video is shown only while the car is parked. Audio continues.',
    'carNoSpeed': 'The car doesn\'t share its speed, so only audio is played.',
    'disclaimer':
        'TVsrael plays live streams that broadcasters publish freely. '
            'All rights belong to their respective owners.',
  };
}
