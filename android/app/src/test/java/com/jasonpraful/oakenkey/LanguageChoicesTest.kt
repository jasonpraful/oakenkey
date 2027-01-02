package com.jasonpraful.oakenkey

import com.jasonpraful.oakenkey.model.CatalogFile
import com.jasonpraful.oakenkey.model.LanguageChoices
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** Covers the same rules as LanguageCatalogTests.swift. */
class LanguageChoicesTest {
    private val all = Json { ignoreUnknownKeys = true }
        .decodeFromString<CatalogFile>(File("../../shared/catalog.json").readText()).packs

    private fun choices(vararg ids: String) = LanguageChoices.of(all.filter { it.id in ids })
    private fun served(vararg ids: String) = choices(*ids).associate { it.code to it.pack.id }
    private fun detectable(vararg ids: String, current: String? = null) =
        LanguageChoices.detectable(choices(*ids), current, "GB").map { it.code }

    @Test fun newerPackTakesOverOnceDownloaded() {
        assertEquals(mapOf("en" to "en-ru-uk", "ru" to "en-ru-uk", "uk" to "en-ru-uk"), served("en-ru-uk"))
        assertEquals(
            mapOf(
                "en-US" to "en", "en-CA" to "en", "en-GB" to "en", "en-AU" to "en",
                "ru" to "en-ru-uk", "uk" to "en-ru-uk",
            ),
            served("en", "en-ru-uk"),
        )
        assertEquals("bn", served("bn", "gu-bn-pa-si-or-as")["bn"])
        val codes = LanguageChoices.of(all).map { it.code }
        assertEquals(codes.distinct(), codes)
    }

    @Test fun savedCodeFollowsThePack() {
        val new = choices("en", "en-ru-uk")
        assertEquals("en-GB", LanguageChoices.find("en", new, "IN")?.code)
        assertEquals("en-US", LanguageChoices.find("en", new, "US")?.code)
        assertEquals("en-US", LanguageChoices.find("en", new, "")?.code)
        assertEquals("en-US", LanguageChoices.find("en-US", new, "GB")?.code)
        assertEquals("en", LanguageChoices.find("en-GB", choices("en-ru-uk"), "GB")?.code)
        assertNull(LanguageChoices.find("fr", new, "GB"))
    }

    @Test fun detectionGetsOneCodePerLanguage() {
        assertEquals(listOf("en-GB", "ru", "uk"), detectable("en", "en-ru-uk"))
        assertEquals(listOf("en-US", "ru", "uk"), detectable("en", "en-ru-uk", current = "en-US"))
        assertEquals(listOf("uz-Latn"), detectable("uz"))
        assertEquals(listOf("ku-Kurmanji", "ku-Sorani"), detectable("ku"))
    }
}
