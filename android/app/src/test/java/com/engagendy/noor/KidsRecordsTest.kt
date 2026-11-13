package com.engagendy.noor

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KidsRecordsTest {
    private fun child(id: String = "c1", stars: Map<Int, Int> = emptyMap()) = KidsProfile(
        id = id, name = "Omar", age = 7, stars = stars, listenMode = false, createdAt = 1_700_000_000)

    private fun note(id: String, created: Long = 100, resolved: Long? = null, ayah: Int = 2) =
        KidsNote(id, 112, ayah, KidsNote.TAJWEED, "madd", created, resolved)

    @Test fun notesCrudAndResolve() {
        var p = KidsRecords.addNote(child(), note("n1"))
        p = KidsRecords.addNote(p, note("n2", ayah = 3))
        assertEquals(2, p.notes.size)
        assertEquals(2, KidsRecords.openNotes(p, 112).size)

        p = KidsRecords.setResolved(p, "n1", 500)
        assertEquals(500L, p.notes.first { it.id == "n1" }.resolvedAt)
        assertEquals(listOf("n2"), KidsRecords.openNotes(p).map { it.id })

        p = KidsRecords.setResolved(p, "n1", null)
        assertTrue(p.notes.first { it.id == "n1" }.isOpen)

        p = KidsRecords.deleteNote(p, "n2")
        assertEquals(listOf("n1"), p.notes.map { it.id })
    }

    @Test fun sessionUpdatesLastPracticedAndNeverMovesBack() {
        var p = KidsRecords.logSession(child(), KidsSession("s1", 112, 1000, KidsSession.NEEDS_WORK))
        assertEquals(1000L, p.lastPracticed[112])
        assertEquals("s1", KidsRecords.lastSession(p, 112)?.id)
        p = KidsRecords.logSession(p, KidsSession("s2", 112, 2000, KidsSession.CLEAN))
        assertEquals(2000L, p.lastPracticed[112])
        assertTrue(KidsRecords.lastSession(p, 112)!!.isClean)
        p = KidsRecords.practiced(p, 112, 1500)
        assertEquals(2000L, p.lastPracticed[112])
        assertEquals(2, p.sessions.size)
    }

    @Test fun statusRules() {
        val p = child(stars = mapOf(112 to 3, 113 to 1))
        assertEquals(KidsSurahStatus.MEMORIZED, KidsRecords.status(p, 112))
        assertEquals(KidsSurahStatus.IN_PROGRESS, KidsRecords.status(p, 113))
        assertEquals(KidsSurahStatus.NOT_STARTED, KidsRecords.status(p, 114))
        val noted = KidsRecords.addNote(p, note("n").copy(surah = 114))
        assertEquals(KidsSurahStatus.IN_PROGRESS, KidsRecords.status(noted, 114))
        val recited = KidsRecords.logSession(p, KidsSession("s", 1, 10, KidsSession.CLEAN))
        assertEquals(KidsSurahStatus.IN_PROGRESS, KidsRecords.status(recited, 1))
    }

    @Test fun dotOnlyWhenShownAndOpen() {
        var p = KidsRecords.addNote(child(), note("n1", ayah = 2))
        p = KidsRecords.addNote(p, note("n2", ayah = 4, resolved = 300))
        assertTrue(KidsRecords.dotAyat(p, 112).isEmpty())
        p = p.copy(showNotesToChild = true)
        assertEquals(setOf(2), KidsRecords.dotAyat(p, 112))
    }

    @Test fun mergeRules() {
        val mine = child().copy(
            name = "Old",
            notes = listOf(note("a", created = 100), note("b", created = 100, resolved = 900)),
            sessions = listOf(KidsSession("s1", 112, 50, KidsSession.CLEAN)),
            lastPracticed = mapOf(112 to 900L, 113 to 10L))
        val file = child().copy(
            name = "New",
            notes = listOf(
                note("a", created = 100, resolved = 400),   // newer than mine → wins
                note("b", created = 100),                   // older than mine → mine kept
                note("c", created = 200)),                  // new
            sessions = listOf(KidsSession("s2", 112, 60, KidsSession.NEEDS_WORK)),
            lastPracticed = mapOf(112 to 500L, 113 to 20L, 1 to 5L),
            showNotesToChild = true)
        val merged = KidsRecords.merge(mine, file)
        assertEquals("New", merged.name)
        assertTrue(merged.showNotesToChild)
        assertEquals(400L, merged.notes.first { it.id == "a" }.resolvedAt)
        assertEquals(900L, merged.notes.first { it.id == "b" }.resolvedAt)
        assertEquals(setOf("a", "b", "c"), merged.notes.map { it.id }.toSet())
        assertEquals(listOf("s1", "s2"), merged.sessions.map { it.id })
        assertEquals(mapOf(112 to 900L, 113 to 20L, 1 to 5L), merged.lastPracticed)
    }

    @Test fun tieGoesToResolvedThenIncoming() {
        val open = note("t", created = 100)
        val resolved = note("t", created = 50, resolved = 100)
        assertEquals(100L, KidsRecords.merge(child().copy(notes = listOf(resolved)),
            child().copy(notes = listOf(open))).notes.single().resolvedAt)
        val mineText = open.copy(text = "mine")
        assertEquals("madd", KidsRecords.merge(child().copy(notes = listOf(mineText)),
            child().copy(notes = listOf(open))).notes.single().text)
    }

    @Test fun exportImportRoundTrip() {
        val p = child(stars = mapOf(112 to 1)).copy(
            notes = listOf(note("n1"), note("n2", resolved = 700)),
            sessions = listOf(KidsSession("s1", 112, 1000, KidsSession.NEEDS_WORK)),
            lastPracticed = mapOf(112 to 1000L),
            showNotesToChild = true)
        val text = KidsBackup.encode(listOf(p), "c1", "")
        assertEquals(1, JSONObject(text).getInt("version"))
        val back = KidsBackup.decode(text)
        assertNotNull(back)
        assertEquals(listOf(p), back!!.profiles)
        assertEquals("c1", back.activeProfile)
        // The open note has no resolvedAt key at all.
        val n1 = JSONObject(text).getJSONArray("profiles").getJSONObject(0)
            .getJSONArray("notes").getJSONObject(0)
        assertFalse(n1.has("resolvedAt"))
    }

    @Test fun versionOneFileWithoutNewFieldsImports() {
        val text = """{"version":1,"profiles":[{"id":"x","name":"Sara","age":5,
            "stars":{"112":2},"listenMode":true,"createdAt":1700000000}],
            "activeProfile":"x","pinHash":""}"""
        val back = KidsBackup.decode(text)!!
        val p = back.profiles.single()
        assertEquals(2, p.stars[112])
        assertTrue(p.notes.isEmpty())
        assertTrue(p.sessions.isEmpty())
        assertTrue(p.lastPracticed.isEmpty())
        assertFalse(p.showNotesToChild)
        // And merging it onto a child with records keeps those records.
        val existing = child("x").copy(notes = listOf(note("n1")), lastPracticed = mapOf(112 to 9L))
        val merged = KidsRecords.merge(existing, p)
        assertEquals(listOf("n1"), merged.notes.map { it.id })
        assertEquals(9L, merged.lastPracticed[112])
        assertEquals("Sara", merged.name)
    }

    @Test fun unknownValuesSurviveAndBadEntriesDrop() {
        val text = """{"version":1,"profiles":[{"id":"x","name":"S","age":7,
            "notes":[{"id":"n","surah":112,"ayah":1,"category":"rhythm","createdAt":5},
                     {"surah":112,"ayah":1},{"id":"z","surah":200,"ayah":1}],
            "sessions":[{"id":"s","surah":112,"date":9,"verdict":"great"}],
            "lastPracticed":{"112":9,"abc":3,"999":1}}]}"""
        val p = KidsBackup.decode(text)!!.profiles.single()
        assertEquals(listOf("rhythm"), p.notes.map { it.category })
        assertEquals("", p.notes.single().text)
        assertNull(p.notes.single().resolvedAt)
        assertFalse(p.sessions.single().isClean)
        assertEquals(mapOf(112 to 9L), p.lastPracticed)
        assertNull(KidsBackup.decode(text.replace("\"version\":1", "\"version\":2")))
    }

    @Test fun readerLayoutRoundTripsAndIsOptional() {
        // Absent → null (band default), and not written back.
        val plain = child()
        assertNull(KidsProfile.fromJson(plain.toJson())!!.readerLayout)
        assertFalse(plain.toJson().has("readerLayout"))
        // Both values survive the profile JSON and the export file.
        for (value in listOf("flow", "ayah")) {
            val p = plain.copy(age = 11, readerLayout = value)
            assertEquals(value, KidsProfile.fromJson(p.toJson())!!.readerLayout)
            val decoded = KidsBackup.decode(KidsBackup.encode(listOf(p), p.id, ""))!!
            assertEquals(value, decoded.profiles.single().readerLayout)
        }
        // Tolerant: unknown values and junk types read as null (band default).
        val future = JSONObject(plain.toJson().toString()).put("readerLayout", "pages")
        assertNull(KidsProfile.fromJson(future)!!.readerLayout)
        val junk = JSONObject(plain.toJson().toString()).put("readerLayout", 3)
        assertNull(KidsProfile.fromJson(junk)!!.readerLayout)
        // Merge: an older file without the field keeps the device's choice.
        val mine = plain.copy(readerLayout = "ayah")
        assertEquals("ayah", KidsRecords.merge(mine, plain).readerLayout)
        assertEquals("flow", KidsRecords.merge(mine, plain.copy(readerLayout = "flow")).readerLayout)
    }

    @Test fun readerLayoutRules() {
        // Below 10 always ayah by ayah, whatever is stored.
        assertEquals(KidsMode.LAYOUT_AYAH, KidsMode.readerLayout(7, "flow"))
        assertEquals(KidsMode.LAYOUT_AYAH, KidsMode.readerLayout(9, null))
        // 10–12: flowing by default (and for unknown values), ayah when chosen.
        assertEquals(KidsMode.LAYOUT_FLOW, KidsMode.readerLayout(10, null))
        assertEquals(KidsMode.LAYOUT_FLOW, KidsMode.readerLayout(12, "pages"))
        assertEquals(KidsMode.LAYOUT_AYAH, KidsMode.readerLayout(11, "ayah"))
    }

    @Test fun childPickerOnlyWithMoreThanOneProfile() {
        assertFalse(KidsMode.needsChildPicker(0))
        assertFalse(KidsMode.needsChildPicker(1))
        assertTrue(KidsMode.needsChildPicker(2))
        assertTrue(KidsMode.needsChildPicker(5))
    }

    // MARK: per-child repeat count ("repeats")

    @Test fun repeatsOverrideReplacesTheAgeDefaultOnlyWhenMemorising() {
        assertEquals(3, KidsMode.repeatCount(5, false, null))
        assertEquals(7, KidsMode.repeatCount(5, false, 7))
        assertEquals(1, KidsMode.repeatCount(5, false, 1))
        // Listening never repeats, whatever is stored.
        assertEquals(1, KidsMode.repeatCount(5, true, 7))
        // Out-of-range values fall back to the band.
        assertEquals(2, KidsMode.repeatCount(8, false, 0))
        assertEquals(2, KidsMode.repeatCount(8, false, 11))
    }

    @Test fun repeatsRoundTripsThroughBackupAndIsOptional() {
        val p = child("c1").copy(repeats = 5)
        val text = KidsBackup.encode(listOf(p), "c1", "")
        assertEquals(5, JSONObject(text).getJSONArray("profiles").getJSONObject(0).getInt("repeats"))
        assertEquals(5, KidsBackup.decode(text)!!.profiles.single().repeats)
        // Unset: no key at all, and it reads back as null.
        val plain = KidsBackup.encode(listOf(child("c2")), "c2", "")
        assertFalse(JSONObject(plain).getJSONArray("profiles").getJSONObject(0).has("repeats"))
        assertEquals(null, KidsBackup.decode(plain)!!.profiles.single().repeats)
        // A bad value in a file is ignored rather than rejected.
        val bad = KidsProfile.fromJson(p.toJson().put("repeats", 99))
        assertEquals(null, bad!!.repeats)
        // Merging keeps the existing count when the incoming file has none.
        assertEquals(5, KidsRecords.merge(p, child("c1")).repeats)
    }
}
