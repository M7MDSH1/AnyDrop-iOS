import Foundation

/// The Browser's ad blocker, made from the Android app's list (engine/AdBlocker.kt: keep the two the same).
/// Safari's content-blocking rules stop requests to ad servers before they leave; nothing on the page is
/// hidden or added.
enum AdBlock {
    /// One rule per ad server, subdomains included, and one per name a site gives its own ad server
    /// (ads.example.com…). "third-party" leaves a company's ads alone on its own site, as on Android.
    /// shortcut: a blocked request fails, where Android answers it with an empty reply or a stand-in script,
    /// so a page that checks for its ad scripts can tell; add stand-ins (a user script) if that bites.
    static var rules: String {
        let servers = hosts.map { "^https?://+([^:/]+\\.)?" + escaped($0) + "[:/]" }
        let ownServers = labels.map { "^https?://+" + escaped($0) + "\\.[^:/]+\\.[^:/]" }
        let rules = (servers + ownServers).map { pattern -> [String: Any] in
            let trigger: [String: Any] = ["url-filter": pattern, "load-type": ["third-party"]]
            return ["trigger": trigger, "action": ["type": "block"]]
        }
        // Strings, arrays and dictionaries always make JSON.
        return String(decoding: try! JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
    }

    private static func escaped(_ host: String) -> String {
        host.replacingOccurrences(of: ".", with: "\\.")
    }

    /// The first part of a host name that marks a site's own ad server: ads.example.com, adserver.example.com…
    private static let labels = ["ads", "ad", "adserver", "adservice", "adsrv", "adserv", "adx", "banners",
                                 "adimg", "adcdn", "pagead", "adclick"]

    /// Ad servers, matched with all their subdomains. Analytics and media hosts are left alone.
    private static let hosts = """
        doubleclick.net googlesyndication.com googleadservices.com googletagservices.com 2mdn.net admob.com
        adservice.google.com adnxs.com adnxs-simple.com adsrvr.org rubiconproject.com pubmatic.com openx.net
        casalemedia.com indexww.com criteo.com criteo.net taboola.com outbrain.com outbrainimg.com
        amazon-adsystem.com media.net adform.net smartadserver.com sascdn.com teads.tv moatads.com
        advertising.com adtechus.com adtech.de yieldmo.com sharethrough.com 3lift.com triplelift.com
        lijit.com sovrn.com bidswitch.net contextweb.com gumgum.com zedo.com revcontent.com mgid.com
        adblade.com serving-sys.com adsafeprotected.com doubleverify.com innovid.com spotxchange.com
        spotx.tv springserve.com tremorhub.com adcolony.com applovin.com applvn.com unityads.unity3d.com
        vungle.com inmobi.com mopub.com smaato.net chartboost.com startappservice.com propellerads.com
        propellerclick.com popads.net popcash.net adsterra.com adsterratech.com exoclick.com exosrv.com
        exdynsrv.com juicyads.com trafficjunky.net trafficjunky.com tsyndicate.com trafficstars.com
        adxpansion.com ero-advertising.com plugrush.com hilltopads.net hilltopads.com clickadu.com
        onclickads.net onclkds.com ad-maven.com a-ads.com bidvertiser.com infolinks.com kontera.com
        chitika.com adroll.com buysellads.com carbonads.com carbonads.net yieldlove.com yieldlab.net
        adition.com ligatus.com plista.com nativo.com connatix.com vidazoo.com primis.tech sekindo.com
        aniview.com undertone.com conversantmedia.com emxdgt.com 33across.com rhythmone.com 1rx.io
        onetag-sys.com e-planning.net adkernel.com adhese.com 360yield.com improvedigital.com smartclip.net
        stickyadstv.com fwmrm.net adswizz.com tapad.com rlcdn.com crwdcntrl.net krxd.net agkn.com
        mathtag.com turn.com simpli.fi eyeota.net adsymptotic.com zemanta.com admixer.net adriver.ru
        yandexadexchange.net adfox.ru an.yandex.ru revenuehits.com adcash.com galaksion.com monetag.com
        llvpn.com luugy.com propu.sh highperformanceformat.com highrevenuegate.com profitablegatecpm.com
        effectivegatecpm.com creativecdn.com adskeeper.com adskeeper.co.uk adnow.com engageya.com content.ad
        zergnet.com dianomi.com lockerdome.com sonobi.com districtm.io adyoulike.com omnitagjs.com
        seedtag.com ogury.com justpremium.com brealtime.com rtbhouse.com id5-sync.com liadm.com pippio.com
        adgrx.com bttrack.com betweendigital.com adtelligent.com vertamedia.com lkqd.net lkqd.com
        optimatic.com bfmio.com ads.yahoo.com gemini.yahoo.com ads.msn.com an.facebook.com ads-twitter.com
        ads.linkedin.com adsco.re adscale.de adspirit.de adtng.com adzerk.net aerserv.com atdmt.com
        atwola.com bannerflow.com bidr.io blismedia.com bluekai.com exelator.com quantserve.com
        scorecardresearch.com everesttech.net flashtalking.com gwallet.com iasds01.com intentiq.com
        ipredictive.com jivox.com kargo.com ladsp.com loopme.me mediavine.com adthrive.com mfadsrvr.com
        mookie1.com netmng.com nexac.com perfectmarket.com playground.xyz postrelease.com pro-market.net
        rfihub.com richaudience.com rqtrk.eu servebom.com servedby-buysellads.com sitescout.com
        smartyads.com socdm.com sonobi.net steelhousemedia.com stackadapt.com tidaltv.com tribalfusion.com
        trustx.org tynt.com unrulymedia.com w55c.net weborama.fr yieldoptimizer.com zeotap.com
        admanmedia.com adpushup.com setupad.net pubgalaxy.com snigelweb.com adnium.com adspyglass.com
        clickaine.com clickadilla.com dtscout.com popmyads.com realsrv.com twinrdsrv.com vdo.ai adsupply.com
        bidgear.com coinad.com cointraffic.io coinzilla.com coinzillatag.com rollerads.com richads.com
        evadav.com datspush.com megapu.sh notix.io adoperator.com trafficforce.com
        """.split(whereSeparator: \.isWhitespace).map(String.init)
}
