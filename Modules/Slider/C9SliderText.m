#import "C9SliderText.h"

NSString *C9LocalizedSliderText(void) {
    static NSDictionary<NSString *, NSString *> *texts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        texts = @{
            @"ar": @"تمرير لفتح القفل",
            @"ca": @"lliscar per desbloquejar",
            @"cs": @"odemkněte přejetím",
            @"da": @"skub for at låse op",
            @"de": @"Entsperren",
            @"el": @"σύρετε για ξεκλείδωμα",
            @"en": @"slide to unlock",
            @"es": @"Deslizar para desbloquear",
            @"es-419": @"Desliza para desbloquear",
            @"fi": @"avaa liu'uttamalla",
            @"fr": @"Déverrouiller",
            @"fr-CA": @"Déverrouiller",
            @"he": @"החלק/י לפתיחה",
            @"hi": @"स्लाइड करके खोलें",
            @"hr": @"povucite za otključavanje",
            @"hu": @"csúsztassa el a feloldáshoz",
            @"id": @"geser-buka",
            @"it": @"scorri per sbloccare",
            @"ja": @"スライドでロック解除",
            @"ko": @"밀어서 잠금해제",
            @"ms": @"luncur - buka kunci",
            @"nb": @"skyv for å låse opp",
            @"nl": @"schuif om te ontgrendelen",
            @"pl": @"odblokuj",
            @"pt": @"deslize para desbloquear",
            @"pt-PT": @"desbloquear",
            @"ro": @"glisați pentru deblocare",
            @"ru": @"Разблокируйте",
            @"sk": @"odomknúť posunutím",
            @"sv": @"dra för att låsa upp",
            @"th": @"เลื่อนเพื่อปลดล็อก",
            @"tr": @"kilidi açmak için kaydırın",
            @"uk": @"посуньте, щоб відімкнути",
            @"vi": @"trượt để mở khóa",
            @"zh-HK": @"滑動解鎖",
            @"zh-Hans": @"滑动来解锁",
            @"zh-Hant": @"滑動來解鎖",
        };
    });
    NSString *language = [NSBundle preferredLocalizationsFromArray:texts.allKeys forPreferences:[NSLocale preferredLanguages]].firstObject;
    // Without a match some language of the list is returned, so check it.
    NSString *wanted = [NSLocale preferredLanguages].firstObject ?: @"en";
    NSString *code = [NSLocale componentsFromLocaleIdentifier:wanted][NSLocaleLanguageCode];
    NSString *found = language ? [NSLocale componentsFromLocaleIdentifier:language][NSLocaleLanguageCode] : nil;
    if ([code isEqualToString:@"no"]) code = @"nb";
    return (code && [code isEqualToString:found]) ? texts[language] : texts[@"en"];
}
