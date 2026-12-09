import Foundation

/// "Translate page", from the Android app (PageTweaks.kt: keep the two the same). Google's website translator,
/// loaded into the page on screen, turns its text into another language in place; the text goes to Google for
/// that. The page stays on its own address, so sign-ins and the ad rules carry on. What the translator draws
/// itself (its bar, a spinner, pop-ups with the original text) is hidden: the Browser's card names Google.
///
/// shortcut: sites whose security policy refuses outside scripts can't be translated this way and say so;
/// an on-device translator would reach them, at the price of a download per language.
enum Translate {
    /// The languages the card offers, as Google's translator names them; the phone's own joins them when it
    /// isn't one. shortcut: the most spoken of its 240 or so; add a code here when one is missed.
    static let languages = ["ar", "bn", "zh-CN", "zh-TW", "cs", "nl", "en", "tl", "fr", "de", "el", "iw", "hi", "hu",
                            "id", "it", "ja", "ko", "ku", "ms", "fa", "pl", "pt", "ro", "ru", "es", "sw", "sv", "th",
                            "tr", "uk", "ur", "vi"]

    /// The language of [tag] ("ar-SA", "zh-Hant-TW"…) as Google's translator names it.
    static func language(of tag: String) -> String {
        let locale = Locale(identifier: tag)
        let code = locale.language.languageCode?.identifier ?? "en"
        switch code {
        case "zh":
            let traditional = locale.language.script?.identifier == "Hant"
                || ["TW", "HK", "MO"].contains(locale.region?.identifier ?? "")
            return traditional ? "zh-TW" : "zh-CN"
        // Google knows Hebrew by its old code and Indonesian by its new one.
        case "he": return "iw"
        case "in": return "id"
        // Its own names for Filipino, Norwegian and Javanese.
        case "fil": return "tl"
        case "nb": return "no"
        case "jv": return "jw"
        default: return code
        }
    }

    /// Starts translating the page into [language], one of [languages].
    static func script(to language: String) -> String {
        """
        (() => {
          if (window.__anydropTranslate) return;
          Object.defineProperty(window, '__anydropTranslate', { value: { failed: false } });
          \(clearCookies)
          document.cookie = 'googtrans=/auto/\(language); path=/';
          const css = document.createElement('style');
          css.textContent = 'iframe.skiptranslate,#goog-gt-tt,.VIpgJd-ZVi9od-aZ2wEe-wOHMyf,.goog-te-spinner-pos{display:none!important}' +
            'body{top:0!important}' +
            '.VIpgJd-yAWNEb-VIpgJd-fmcmS-sn54Q,.goog-text-highlight{background:none!important;box-shadow:none!important}';
          (document.head || document.documentElement).appendChild(css);
          window.__anydropTranslateStart = () => {
            const box = document.body.appendChild(document.createElement('div'));
            box.style.display = 'none';
            new google.translate.TranslateElement({ pageLanguage: 'auto', autoDisplay: false }, box);
          };
          const script = document.createElement('script');
          script.src = 'https://translate.google.com/translate_a/element.js?cb=__anydropTranslateStart&hl=\(language)';
          script.onerror = () => {
            window.__anydropTranslate.failed = true;
            \(clearCookies)
          };
          (document.head || document.documentElement).appendChild(script);
        })();
        """
    }

    /// How the translation is going: "done", "failed" (the page refused the translator's script) or "" (not yet).
    static let state = "(()=>{const t=window.__anydropTranslate;return !t?'':t.failed?'failed':"
        + "/(^| )translated-(ltr|rtl)( |$)/.test(document.documentElement.className)?'done':''})()"

    /// Forgets the page's language and loads it again: as its site wrote it when the site is no longer
    /// translated, in the newly picked language when it still is.
    static let reset = clearCookies + " location.reload();"

    /// "foreign" when the page is in another language than each of [languages] ("ar-SA"…), else "". Worked out
    /// on the phone from the page's own text; nothing is sent anywhere.
    static func foreign(_ languages: [String]) -> String {
        "[" + languages.map { "'\($0)'" }.joined(separator: ",") + "].every(" + foreignPage + ") ? 'foreign' : ''"
    }

    // The translator copies its cookie to the site's parent domains and reads those first: a language left
    // there would win and would outlive "Show original", so it is cleared at every level.
    private static let clearCookies = "for (let host = location.hostname.split('.'), gone = 'googtrans=; expires=Thu, "
        + "01 Jan 1970 00:00:00 GMT; path=/'; host.length; host.shift()) { document.cookie = gone; "
        + "document.cookie = gone + '; domain=.' + host.join('.'); }"

    // A page that says it is in the phone's language is taken at its word. Otherwise the letters decide: under a
    // fifth of them in the phone's script is foreign. Another language a page names counts only in the same script,
    // because templates leave lang="en" on Arabic pages.
    private static let foreignPage = #"""
        ((phone) => {
          const text = ((document.body && document.body.innerText) || '').slice(0, 4000);
          const letters = (text.match(/\p{L}/gu) || []).length;
          if (letters < 40) return false;
          try {
            const own = new Intl.Locale(phone).maximize();
            let page = null;
            try { page = new Intl.Locale(document.documentElement.lang).maximize(); } catch (e) {}
            if (page && page.language === own.language) return false;
            const script = { Hans: 'Hani', Hant: 'Hani', Jpan: 'Hira', Kore: 'Hang' }[own.script] || own.script;
            const mine = (text.match(new RegExp('\\p{Script=' + script + '}', 'gu')) || []).length;
            if (mine * 5 < letters) return true;
            return !!page && page.script === own.script;
          } catch (e) {
            return false;
          }
        })
        """#
}
