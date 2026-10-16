import XCTest
@testable import QuranAudio

final class ReciterTests: XCTestCase {
    func testAyahFileNaming() {
        XCTAssertEqual(Reciter.fileName(surah: 1, ayah: 1), "001001.mp3")
        XCTAssertEqual(Reciter.fileName(surah: 2, ayah: 255), "002255.mp3")
        XCTAssertEqual(Reciter.fileName(surah: 114, ayah: 6), "114006.mp3")
    }

    func testRemoteURLsWithFallback() {
        let urls = Reciter.alafasy.urls(surah: 1, ayah: 7)
        XCTAssertEqual(urls.count, 4)
        XCTAssertEqual(urls[0].absoluteString,
                       "https://everyayah.com/data/Alafasy_128kbps/001007.mp3")
        XCTAssertEqual(urls[1].absoluteString,
                       "https://mirrors.quranicaudio.com/everyayah/Alafasy_128kbps/001007.mp3")
        XCTAssertEqual(urls[2].absoluteString,
                       "https://verses.quran.foundation/Alafasy/mp3/001007.mp3")
        XCTAssertEqual(urls[3].absoluteString,
                       "https://cdn.islamic.network/quran/audio/128/ar.alafasy/7.mp3")
        // Every reciter has at least the mirror fallback; the popular ones
        // also have the two independent CDNs.
        for reciter in Reciter.allCases {
            XCTAssertGreaterThanOrEqual(reciter.urls(surah: 2, ayah: 255).count, 2, reciter.rawValue)
        }
        XCTAssertEqual(Reciter.husary.urls(surah: 2, ayah: 255).count, 3)
        XCTAssertEqual(Reciter.ghamdi.urls(surah: 2, ayah: 255).count, 2)
        XCTAssertEqual(Reciter.sudais.urls(surah: 2, ayah: 255)[3].absoluteString,
                       "https://cdn.islamic.network/quran/audio/192/ar.abdurrahmaansudais/262.mp3")
        XCTAssertEqual(Reciter.minshawiMujawwad.urls(surah: 114, ayah: 6)[2].absoluteString,
                       "https://verses.quran.foundation/Minshawi/Mujawwad/mp3/114006.mp3")
        // Hosts never repeat within one candidate list.
        for reciter in Reciter.allCases {
            let hosts = reciter.urls(surah: 1, ayah: 1).map { $0.host ?? "" }
            XCTAssertEqual(Set(hosts).count, hosts.count, reciter.rawValue)
        }
    }

    func testGlobalAyahNumbering() {
        XCTAssertEqual(AudioSources.ayahCounts.count, 114)
        XCTAssertEqual(AudioSources.ayahCounts.reduce(0, +), 6236)
        XCTAssertEqual(AudioSources.globalAyahNumber(surah: 1, ayah: 1), 1)
        XCTAssertEqual(AudioSources.globalAyahNumber(surah: 2, ayah: 1), 8)
        XCTAssertEqual(AudioSources.globalAyahNumber(surah: 2, ayah: 255), 262)
        XCTAssertEqual(AudioSources.globalAyahNumber(surah: 114, ayah: 6), 6236)
    }

    func testHostHealthOrdersDeadHostsLast() {
        let health = HostHealth()
        let urls = Reciter.alafasy.urls(surah: 1, ayah: 1)
        XCTAssertEqual(health.ordered(urls), urls)
        health.markDown(urls[0])
        XCTAssertTrue(health.isDown(urls[0]))
        XCTAssertEqual(health.ordered(urls), Array(urls[1...]) + [urls[0]])
        // The cooldown expires on its own …
        let later = Date().addingTimeInterval(HostHealth.cooldown + 1)
        XCTAssertFalse(health.isDown(urls[0], now: later))
        XCTAssertEqual(health.ordered(urls, now: later), urls)
        // … and a success clears it immediately.
        health.markDown(urls[1])
        health.markUp(urls[1])
        XCTAssertFalse(health.isDown(urls[1]))
    }

    // MARK: - Warsh

    func testWarshReciters() {
        XCTAssertEqual(Reciter.all(riwayah: .warsh), [.dosaryWarsh])
        XCTAssertEqual(Reciter.all(riwayah: .hafs).count + 1, Reciter.allCases.count)
        XCTAssertTrue(Reciter.all(riwayah: .hafs).allSatisfy { $0.riwayah == .hafs })
        XCTAssertEqual(Reciter.alafasy.riwayah, .hafs)
        XCTAssertNil(Reciter.dosaryWarsh.qfTimingId)
        XCTAssertEqual(Reciter.dosaryWarsh.flag, "🇸🇦")
        XCTAssertEqual(Reciter.dosaryWarsh.arabicName, "إبراهيم الدوسري (ورش)")
        XCTAssertEqual(Reciter.dosaryWarsh.englishName, "Ibrahim Al-Dosary (Warsh)")
        // The removed Jazaery raw value must not resolve (stored prefs fall back).
        XCTAssertNil(Reciter(rawValue: "jazaeryWarsh"))
    }

    func testWarshNestedFolderURLs() {
        let urls = Reciter.dosaryWarsh.urls(surah: 1, ayah: 1)
        XCTAssertEqual(urls[0].absoluteString,
                       "https://everyayah.com/data/warsh/warsh_ibrahim_aldosary_128kbps/001001.mp3")
        XCTAssertEqual(urls[1].absoluteString,
                       "https://mirrors.quranicaudio.com/everyayah/warsh/warsh_ibrahim_aldosary_128kbps/001001.mp3")
        XCTAssertEqual(Reciter.dosaryWarsh.url(surah: 114, ayah: 6).absoluteString,
                       "https://everyayah.com/data/warsh/warsh_ibrahim_aldosary_128kbps/114006.mp3")
    }

    func testCachePathsNeverNestFolders() {
        for reciter in Reciter.allCases {
            XCTAssertFalse(reciter.cacheFolder.contains("/"), reciter.rawValue)
            let url = AudioCache.downloadedURL(reciter: reciter, surah: 2, ayah: 286)
            XCTAssertEqual(url.lastPathComponent, "002286.mp3")
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, reciter.cacheFolder)
            XCTAssertEqual(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent,
                           "recitations")
        }
        XCTAssertEqual(AudioCache.downloadedURL(reciter: .dosaryWarsh, surah: 1, ayah: 1)
                        .deletingLastPathComponent().lastPathComponent, "dosaryWarsh")
    }

    // MARK: - Translated readings

    func testTranslationVoiceOrderAndDefault() {
        XCTAssertEqual(TranslationVoice.allCases.first, TranslationVoice.none)
        XCTAssertEqual(TranslationVoice.allCases,
                       [.none, .english, .urdu, .persian, .bosnian, .azerbaijani])
        XCTAssertEqual(TranslationVoice.defaultsKey, "audio.translation")
        XCTAssertEqual(TranslationVoice(rawValue: "") ?? .none, TranslationVoice.none)
        XCTAssertEqual(TranslationVoice.english.displayName(arabicUI: true), "الإنجليزية · إبراهيم ووك")
        XCTAssertEqual(TranslationVoice.english.displayName(arabicUI: false), "English · Ibrahim Walk")
    }

    func testTranslationVoiceURLs() {
        XCTAssertTrue(TranslationVoice.none.urls(surah: 1, ayah: 1).isEmpty)
        XCTAssertNil(TranslationVoice.none.url(surah: 1, ayah: 1))
        let expected: [TranslationVoice: String] = [
            .english: "English/Sahih_Intnl_Ibrahim_Walk_192kbps",
            .urdu: "translations/urdu_shamshad_ali_khan_46kbps",
            .persian: "translations/Fooladvand_Hedayatfar_40Kbps",
            .bosnian: "translations/besim_korkut_ajet_po_ajet",
            .azerbaijani: "translations/azerbaijani/balayev",
        ]
        for (voice, folder) in expected {
            let urls = voice.urls(surah: 2, ayah: 286)
            XCTAssertGreaterThanOrEqual(urls.count, 2, voice.rawValue)
            XCTAssertEqual(urls[0].absoluteString, "https://everyayah.com/data/\(folder)/002286.mp3")
            XCTAssertEqual(urls[1].absoluteString,
                           "https://mirrors.quranicaudio.com/everyayah/\(folder)/002286.mp3")
        }
    }

    func testTranslationVoiceExtraSources() {
        XCTAssertEqual(TranslationVoice.english.urls(surah: 2, ayah: 286).count, 3)
        XCTAssertEqual(TranslationVoice.english.urls(surah: 2, ayah: 286)[2].absoluteString,
                       "https://cdn.islamic.network/quran/audio/192/en.walk/293.mp3")
        XCTAssertEqual(TranslationVoice.urdu.urls(surah: 1, ayah: 1).last?.absoluteString,
                       "https://cdn.islamic.network/quran/audio/64/ur.khan/1.mp3")
        XCTAssertEqual(TranslationVoice.bosnian.urls(surah: 1, ayah: 1).count, 2)
    }

    func testTranslationCacheFolderIsSanitised() {
        XCTAssertNil(TranslationVoice.none.cacheFolder)
        XCTAssertEqual(TranslationVoice.azerbaijani.cacheFolder, "translations_azerbaijani_balayev")
        XCTAssertEqual(TranslationVoice.english.cacheFolder, "English_Sahih_Intnl_Ibrahim_Walk_192kbps")
        for voice in TranslationVoice.allCases where voice != .none {
            XCTAssertFalse(voice.cacheFolder!.contains("/"))
            let url = AudioCache.downloadedURL(voice: voice, surah: 114, ayah: 6)!
            XCTAssertEqual(url.lastPathComponent, "114006.mp3")
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, voice.cacheFolder)
            XCTAssertEqual(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent,
                           "recitations")
            // Never collides with a reciter's folder.
            XCTAssertFalse(Reciter.allCases.map(\.cacheFolder).contains(voice.cacheFolder!))
        }
        XCTAssertNil(AudioCache.downloadedURL(voice: .none, surah: 1, ayah: 1))
    }

    func testSurahDownloadIncludesTranslation() {
        let arabicOnly = SurahDownloader.tracks(reciter: .alafasy, translation: .none, surah: 1, ayahCount: 7)
        XCTAssertEqual(arabicOnly.count, 7)
        let pairs = SurahDownloader.tracks(reciter: .alafasy, translation: .urdu, surah: 1, ayahCount: 7)
        XCTAssertEqual(pairs.count, 14)
        XCTAssertEqual(pairs[0].track.cacheFolder, "alafasy")
        XCTAssertEqual(pairs[1].track.cacheFolder, "translations_urdu_shamshad_ali_khan_46kbps")
        XCTAssertEqual(pairs[1].ayah, 1)
        XCTAssertEqual(pairs.last?.ayah, 7)
    }

    /// Every reciter's folder carries a bitrate, so the whole-Quran size
    /// estimate never falls back to a guess.
    func testWholeQuranEstimate() {
        for reciter in Reciter.allCases {
            XCTAssertNotNil(QuranDownloadManager.bitrate(folder: reciter.folder), reciter.rawValue)
        }
        XCTAssertEqual(QuranDownloadManager.bitrate(folder: "warsh/warsh_ibrahim_aldosary_128kbps"), 128)
        XCTAssertEqual(QuranDownloadManager.bitrate(folder: "translations/Fooladvand_Hedayatfar_40Kbps"), 40)
        // 128 kbps x 6.5 h = 374.4 MB, rounded to 10 MB.
        XCTAssertEqual(QuranDownloadManager.estimatedBytes(for: .dosaryWarsh), 370_000_000)
        XCTAssertEqual(QuranDownloadManager.estimatedBytes(for: .abdulBasit), 560_000_000)
    }
}
