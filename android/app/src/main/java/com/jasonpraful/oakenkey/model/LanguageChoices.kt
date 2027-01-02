package com.jasonpraful.oakenkey.model

/** A language that can be dictated, and the pack it runs on. */
data class LanguageChoice(val code: String, val pack: LanguagePack)

/** Follows the same rules as LanguageCatalog.swift. */
object LanguageChoices {
    fun baseCode(code: String): String = code.substringBefore('-').substringBefore('_').lowercase()

    /**
     * What each language runs on, given these packs. English is in two packs, and the
     * newer one wins. The older one still serves it until the newer is here. At the
     * same version, the pack with more variants wins, then the first.
     */
    fun of(packs: List<LanguagePack>): List<LanguageChoice> {
        val winner = packs.flatMap { it.langs }.map(::baseCode).distinct().associateWith { base ->
            packs.filter { pack -> pack.langs.any { baseCode(it) == base } }.maxWith(
                compareBy({ it.version }, { pack -> pack.langs.count { baseCode(it) == base } })
            )
        }
        return packs.flatMap { pack ->
            pack.langs.filter { winner[baseCode(it)] == pack }.map { LanguageChoice(it, pack) }
        }
    }

    /**
     * The choice for a code that may come from another pack: "en" is saved on phones
     * that now have "en-GB", and the other way round.
     */
    fun find(code: String, choices: List<LanguageChoice>, region: String?): LanguageChoice? {
        fun normal(code: String) = code.replace('_', '-').lowercase()
        return choices.firstOrNull { normal(it.code) == normal(code) }
            ?: preferredVariant(choices.filter { baseCode(it.code) == baseCode(code) }, region)
    }

    /**
     * One code per language for auto-detection, because it cannot hear a spelling or a
     * script. Kurdish is the exception: it does tell Sorani from Kurmanji.
     * [current] is what dictation starts in. Hearing that language again must give the
     * same code, or the engine would start over for nothing.
     */
    fun detectable(choices: List<LanguageChoice>, current: String?, region: String?): List<LanguageChoice> =
        choices.groupBy { baseCode(it.code) }.flatMap { (base, variants) ->
            if (base == "ku") variants else listOfNotNull(variants.firstOrNull { it.code == current } ?: preferredVariant(variants, region))
        }

    /**
     * English follows the spelling of the region. Everything else takes its first
     * variant, which is the model's default.
     */
    private fun preferredVariant(variants: List<LanguageChoice>, region: String?): LanguageChoice? {
        val first = variants.firstOrNull() ?: return null
        if (baseCode(first.code) != "en" || region.isNullOrEmpty()) return first
        // Apart from these, English-speaking regions spell as in Britain.
        val american = setOf("US", "PH", "PR", "LR", "GU", "VI", "AS", "MP", "UM")
        val wanted = when (region) {
            "CA", "AU" -> region
            in american -> "US"
            else -> "GB"
        }
        return variants.firstOrNull { it.code.equals("en-$wanted", ignoreCase = true) } ?: first
    }
}
