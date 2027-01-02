import Foundation

/// Lightweight, zero-latency English word-frequency trie, bigram table, and
/// indexed swipe lexicon.
///
/// Used for three things during fast typing:
/// 1. Dynamic hit-target expansion on touch-down (< 0.01 ms, zero IPC): when a
///    thumb lands near the border between two keys (e.g. `h`/`j` after `t`, or
///    `t`/`g` after `wha`), likely next letters expand their invisible hit area.
/// 2. Spatial autocorrect candidates & missed-space splitting (`tellme` ->
///    `tell me`) when `UITextChecker` misses 2-key QWERTY slips like `abotj` or
///    `histiey`.
/// 3. Pre-indexed `(firstLetter, lastLetter)` frequency-ranked English swipe
///    vocabulary so `SwipeDecoder` evaluates every plausible everyday word in
///    < 2 ms without hitting `UITextChecker`'s 20-completion / 50-lookup caps.
final class TypingLanguageModel: @unchecked Sendable {
    static let shared = TypingLanguageModel()

    struct WordEntry {
        let word: String
        let weight: Double
    }

    struct SwipeEntry {
        /// Display form (preserves apostrophes and `I`'s capital, e.g. `"don't"`, `"I'm"`).
        let word: String
        /// Lowercase a–z letters for geometry.
        let letters: [Character]
        /// Consecutive duplicate letters collapsed (e.g. `"hello"` -> `["h", "e", "l", "o"]`).
        let collapsed: [Character]
        /// Frequency prior bonus in `[0, 0.48]`.
        let frequencyBonus: Double
    }

    struct BucketKey: Hashable {
        let first: Character
        let last: Character
    }

    private final class TrieNode {
        var children: [Character: TrieNode] = [:]
        var totalWeight: Double = 0
        var wordWeight: Double = 0
    }

    private let root = TrieNode()
    private let wordWeights: [String: Double]
    private let wordsByLength: [Int: [WordEntry]]
    private let bigrams: [Character: [Character: Double]]
    private let swipeBuckets: [BucketKey: [SwipeEntry]]

    init(words: [String] = TypingLanguageModel.rankedEnglishWords) {
        var weights: [String: Double] = [:]
        var byLength: [Int: [WordEntry]] = [:]
        var bigramTotals: [Character: [Character: Double]] = [:]
        var buckets: [BucketKey: [SwipeEntry]] = [:]

        for (rank, raw) in words.enumerated() {
            let lower = raw.lowercased()
            guard !lower.isEmpty, weights[lower] == nil else { continue }
            // Smooth Zipf-like weight: top words dominate, tail words still register.
            let weight = 1000.0 / pow(Double(rank) + 8.0, 0.90)
            weights[lower] = weight
            byLength[lower.count, default: []].append(WordEntry(word: lower, weight: weight))

            var node = root
            node.totalWeight += weight
            var prev: Character?
            var letters: [Character] = []
            letters.reserveCapacity(lower.count)
            for ch in lower where ("a"..."z").contains(ch) {
                letters.append(ch)
                let next = node.children[ch] ?? {
                    let created = TrieNode()
                    node.children[ch] = created
                    return created
                }()
                next.totalWeight += weight
                node = next
                if let p = prev {
                    bigramTotals[p, default: [:]][ch, default: 0] += weight
                }
                prev = ch
            }
            node.wordWeight = weight

            if letters.count >= 2, let first = letters.first, let last = letters.last {
                var collapsed: [Character] = []
                collapsed.reserveCapacity(letters.count)
                for ch in letters where ch != collapsed.last {
                    collapsed.append(ch)
                }
                if collapsed.count >= 2 {
                    let normalized = min(1.0, log10(1.0 + weight) / log10(150.0))
                    let bonus = 0.08 + 0.36 * normalized
                    let display = Self.swipeDisplayForm(for: lower)
                    let entry = SwipeEntry(word: display, letters: letters, collapsed: collapsed, frequencyBonus: bonus)
                    buckets[BucketKey(first: first, last: last), default: []].append(entry)
                }
            }
        }

        // Normalize bigrams per preceding letter.
        var normalizedBigrams: [Character: [Character: Double]] = [:]
        for (first, nexts) in bigramTotals {
            let sum = nexts.values.reduce(0, +)
            guard sum > 0 else { continue }
            normalizedBigrams[first] = nexts.mapValues { $0 / sum }
        }

        self.wordWeights = weights
        self.wordsByLength = byLength
        self.bigrams = normalizedBigrams
        self.swipeBuckets = buckets
    }

    private static func swipeDisplayForm(for lower: String) -> String {
        switch lower {
        case "i'm": return "I'm"
        case "i've": return "I've"
        case "i'll": return "I'll"
        case "i'd": return "I'd"
        default: return lower
        }
    }

    func contains(_ word: String) -> Bool {
        wordWeights[word.lowercased()] != nil
    }

    func swipeCandidates(first: Character, last: Character) -> [SwipeEntry] {
        swipeBuckets[BucketKey(first: first, last: last)] ?? []
    }

    /// Frequency bonus in [0, 0.55] for autocorrect ranking (higher for everyday words).
    func frequencyBonus(for word: String) -> Double {
        guard let weight = wordWeights[word.lowercased()] else { return 0 }
        let normalized = min(1.0, log10(1.0 + weight) / log10(150.0))
        return 0.22 + 0.33 * normalized
    }

    /// Normalized next-letter probabilities [0...1] for the given lowercase word
    /// prefix. Returns `hasStrongMatch == true` when the prefix exists in the
    /// trie with enough support to penalize impossible neighbour keys.
    func nextLetterProbabilities(after prefix: String) -> (probabilities: [Character: Double], hasStrongMatch: Bool) {
        let clean = prefix.lowercased().filter { ("a"..."z").contains($0) }
        var node = root
        var matchedTrie = true
        for ch in clean {
            guard let next = node.children[ch] else {
                matchedTrie = false
                break
            }
            node = next
        }

        if matchedTrie, !node.children.isEmpty {
            let sum = node.children.values.reduce(0.0) { $0 + $1.totalWeight }
            if sum > 0 {
                var probs: [Character: Double] = [:]
                probs.reserveCapacity(node.children.count)
                for (ch, child) in node.children {
                    probs[ch] = child.totalWeight / sum
                }
                return (probs, !clean.isEmpty && sum > 0.5)
            }
        }

        if let last = clean.last, let nexts = bigrams[last] {
            return (nexts, false)
        }
        return ([:], false)
    }

    /// Common-word spatial candidates within length ±1 of `typed` whose first
    /// letter is close to `typed.first` (or a swap with the second letter).
    func spatialCandidates(for typed: String, limit: Int = 8, cost: (String, String) -> Double) -> [String] {
        let lower = typed.lowercased()
        guard lower.count >= 3, let first = lower.first else { return [] }
        let second = lower.dropFirst().first
        let minLen = max(2, lower.count - 1)
        let maxLen = lower.count + 1

        var best: [(word: String, score: Double)] = []
        best.reserveCapacity(limit + 1)

        for len in minLen...maxLen {
            guard let bucket = wordsByLength[len] else { continue }
            for entry in bucket {
                guard let candidateFirst = entry.word.first else { continue }
                if candidateFirst != first,
                   candidateFirst != second,
                   !Self.areCloseKeys(first, candidateFirst) {
                    continue
                }
                let c = cost(lower, entry.word)
                if c <= 2.3 {
                    let score = c - frequencyBonus(for: entry.word)
                    if best.count < limit {
                        best.append((entry.word, score))
                        if best.count == limit { best.sort { $0.score < $1.score } }
                    } else if score < best[limit - 1].score {
                        best[limit - 1] = (entry.word, score)
                        best.sort { $0.score < $1.score }
                    }
                }
            }
        }
        if best.count < limit { best.sort { $0.score < $1.score } }
        return best.map(\.word)
    }

    /// Splits a missed-space compound like `tellme` into `tell me` when both
    /// halves are high-frequency standalone English words.
    func splitCompound(_ typed: String) -> String? {
        let lower = typed.lowercased()
        guard lower.count >= 4, lower.allSatisfy({ ("a"..."z").contains($0) }) else { return nil }
        var bestSplit: (phrase: String, score: Double)?
        for splitIndex in 1..<(lower.count) {
            let idx = lower.index(lower.startIndex, offsetBy: splitIndex)
            let left = String(lower[..<idx])
            let right = String(lower[idx...])
            if left.count == 1 && left != "i" && left != "a" { continue }
            if right.count == 1 && right != "i" && right != "a" { continue }
            guard let lw = wordWeights[left], let rw = wordWeights[right] else { continue }
            guard lw >= 2.5, rw >= 2.5 else { continue }
            let combined = min(lw, rw) + 0.25 * max(lw, rw)
            if bestSplit == nil || combined > bestSplit!.score {
                let leftFormatted = left == "i" ? "I" : left
                let rightFormatted = right == "i" ? "I" : right
                bestSplit = ("\(leftFormatted) \(rightFormatted)", combined)
            }
        }
        return bestSplit?.phrase
    }

    private static let keyPositions: [Character: (x: Double, y: Double)] = {
        var map: [Character: (Double, Double)] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                map[letter] = (Double(column) + [0, 0.5, 1.5][row], Double(row))
            }
        }
        return map
    }()

    private static func areCloseKeys(_ a: Character, _ b: Character) -> Bool {
        guard let p = keyPositions[a], let q = keyPositions[b] else { return false }
        return hypot(p.x - q.x, p.y - q.y) < 1.35
    }

    /// Frequency-ranked everyday English vocabulary (most common first).
    static let rankedEnglishWords: [String] = """
    the be to of and a in that have i it for not on with he as you do at this but his by from they we say her she or an \
    will my one all would there their what so up out if about who get which go me when make can like time no just him \
    know take people into year your good some could them see other than then now look only come its over think also back \
    after use two how our work first well way even new want because any these give day most us is are was were been has \
    had did said got going really very much more here where why too still never always again thanks thank please yes yeah \
    okay ok hello hey hi sorry great nice love need help let try maybe today tomorrow tonight morning evening night week \
    month home house food dinner lunch coffee meet meeting talk call phone message send sent email soon later before while \
    through down off same another around every something nothing anything everything someone everyone anyone should must \
    might may being doing made makes making came coming goes went gone done long little big old young small right left \
    next last few many own both those such each between against during without within under does don't can't won't it's \
    i'm that's what's you're they're we're he's she's didn't doesn't isn't wasn't haven't sure already though thought \
    enough almost probably actually definitely different important happy birthday friend friends family believe receive \
    tell told ask asked feel felt find found keep leave leaving start started stop wait waiting watch play run move live \
    show part place point problem question answer thing things world school life hand man woman children child name number \
    water money car better best bad hard easy early late ready free full open close change check read write wrote buy \
    order pay weather weekend beautiful amazing awesome which whether together tried until true fact alter fix works fast \
    slow slowly accurate accuracy keyboard haptics weird times press presses key keys space swipe tap icon history paste \
    clipboard remove keep instead default open opens opened opening button screen video recording test build upload \
    update updated updates issue issues bug bugs broken working worked better worse less lot lots bit quite pretty super \
    totally completely exactly basically literally honestly seriously obviously clearly simply quickly easily carefully \
    directly immediately suddenly finally recently currently usually normally often sometimes rarely ever whenever wherever \
    whatever whoever however therefore although unless since until while after before during above below behind beside \
    inside outside toward towards across along among beyond near far away close forward backward straight ahead side front \
    top bottom middle center edge corner line row column page text word words letter letters sentence paragraph note notes \
    list item items menu tab bar view window app apps device phone iphone ipad mac computer laptop display sound audio \
    voice mic microphone speak speaking spoken listen listening hear heard hearing saying says talking talked chat chatting \
    reply replied replying comment comments post posted share shared sharing link links file files folder image photo \
    photos picture pictures video videos music song songs movie movies game games book books story stories news article \
    blog website site search searching found result results option options setting settings mode state status level value \
    values count total size width height speed rate delay second seconds minute minutes hour hours yesterday monday tuesday \
    wednesday thursday friday saturday sunday january february march april may june july august september october november \
    december spring summer autumn fall winter north south east west city town street road address country state area local \
    global public private personal account profile login password code pin token secret security privacy permission access \
    allow allowed enable enabled disable disabled turn turned switch switched toggle toggled select selected choose chose \
    chosen pick picked add added adding remove removed removing delete deleted deleting clear cleared reset edit edited \
    editing save saved saving copy copied copying cut undo redo cancel confirm accept agree continue finish finished done \
    complete completed start starting begin began begun end ended ending create created creating build built building run \
    running ran launch launched stop stopped pause paused resume resumed reload refresh sync synced connect connected \
    disconnect download downloaded downloading install installed installing upgrade upgraded publish published release \
    released ship shipped deploy deployed push pushed pull pulled merge merged branch commit check checked verify verified \
    tested testing debug fix fixed fixing solve solved solving improve improved improving clean cleaned support supported \
    require required need needed needs want wanted wants hope hoped wish wished plan planned planning decide decided agree \
    agreed disagree expect expected remember remembered forget forgot forgotten understand understood realize realized \
    notice noticed wonder wondered guess guessed suppose assume imagine consider explain explained describe described \
    mention mentioned suggest suggested recommend recommended offer offered promise promised refuse refused accept accepted \
    let letting help helped helping thank thanked apologize sorry excuse welcome congrats congratulations cheers bye \
    goodbye sleep sleeping slept wake woke awake tired hungry thirsty sick fine cool sweet fun funny crazy wild strange \
    odd normal usual typical common rare special unique favorite popular famous real actual false wrong correct incorrect \
    exact precise clear obvious simple difficult tough complex heavy light strong weak loud quiet silent soft smooth rough \
    sharp dull bright dark warm cold hot dry wet dirty fresh stale empty crowded busy available set active passive alive \
    dead safe dangerous careful careless polite rude kind mean honest fair unfair smart clever wise silly stupid serious \
    calm angry mad upset sad glad proud excited nervous scared worried stressed relaxed bored curious surprised shocked \
    confused amazed impressed grateful thankful lucky unlucky rich poor cheap expensive worth cost price paid paying spend \
    spent spending earn earned borrow lend owe charge bill receipt refund discount deal sale shop store market mall \
    restaurant cafe kitchen breakfast brunch snack drink tea juice milk beer wine pizza burger pasta salad soup bread \
    cheese butter egg eggs meat chicken beef fish rice fruit apple banana orange grape lemon berry cake cookie chocolate \
    candy ice cream sugar salt pepper spice oil room bedroom bathroom office desk chair table bed couch sofa door wall \
    floor ceiling roof garden yard park tree flower grass river lake sea ocean beach mountain hill forest island sky sun \
    moon star stars cloud clouds rain snow wind storm thunder lightning fire earth ground stone rock sand mud dust air gas \
    heat shadow color colour red blue green yellow purple pink brown black white grey gray silver gold body head face eye \
    eyes ear ears nose mouth lip lips tooth teeth tongue neck shoulder arm arms hands finger fingers thumb thumbs leg legs \
    knee foot feet chest heart mind brain blood skin hair bone breath smile laugh cry tear tears hug kiss wave nod shake \
    point grab hold touch push pull lift drop throw catch kick hit beat break broke broken cut hurt heal grow grew grown \
    stand stood sit sat lie lay walk walked jump jumped climb swim fly flew drive drove ride rode travel trip flight train \
    bus bike boat ship ticket hotel airport station map direction turn arrive arrived return returned visit visited stay \
    stayed join joined follow followed lead led greet invite invited host party event wedding concert show festival holiday \
    vacation rest relax enjoy enjoyed celebrate celebrated win won lose lost tie draw score team player coach captain match \
    race sport football soccer basketball tennis golf baseball hockey cricket chess class course lesson lecture exam quiz \
    grade study studied learn learned teach taught teacher student professor college university degree major library \
    research project paper report essay presentation speech company business firm startup manager boss director ceo founder \
    client customer user partner vendor product service feature design layout style theme brand market sales growth revenue \
    profit budget goal target strategy roadmap milestone deadline schedule calendar date reminder alarm timer clock watch \
    mail inbox forward attach attachment document pdf sheet slide chart graph table data info detail details summary \
    overview review feedback rating memo log record archive backup version draft final sample example demo preview \
    screenshot capture clip frame pixel grid title header footer section card modal sheet alert popup toast banner badge \
    logo symbol emoji font bold italic underline url domain server host cloud network wifi internet signal latency error \
    warning crash freeze lag stutter glitch dropped missed typo typos spell spelling grammar auto autocorrect suggestion \
    suggestions predict prediction gesture multitouch slide drag scroll zoom pinch click double triple single repeat \
    instant faster fastest quicker quickest rapid smoother snappy responsive precision reliable consistent solid minimal \
    native custom manual automatic intelligent offline online previous main major minor primary secondary extra bonus \
    general basic standard average modern classic past present future short tall high low deep shallow wide narrow thick \
    thin large huge giant massive tiny mini micro mega ultra half quarter third pair couple dozen hundred thousand million \
    billion zero three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen \
    nineteen twenty thirty forty fifty sixty seventy eighty ninety fourth fifth sixth seventh eighth ninth tenth once \
    myself yourself himself herself itself ourselves themselves mine yours ours theirs somebody somewhere anybody \
    anywhere everybody everywhere nobody nowhere whose whom there's here's where's who's how's when's why's let's ain't \
    aren't couldn't shouldn't wouldn't mustn't needn't mightn't hadn't hasn't wasn't weren't doesn't you've we've they've \
    i've you'll we'll they'll i'll he'll she'll it'll that'll you'd we'd they'd i'd he'd she'd it'd that'd would've \
    could've should've might've must've y'all o'clock \
    type typed typing types swiped swiping swipes works worked working feels feeling felt seems seemed seeming looks looked \
    looking takes took taken taking gives gave given giving gets getting gotten makes making goes going comes coming knows \
    knew known knowing thinks thought thinking sees saw seen seeing wants wanting uses used using finds finding tells \
    telling asks asking tries trying calls calling keeps kept keeping lets leaving means meant meaning puts putting brings \
    brought bringing begins beginning hears runs moves lives believes holds held holding happens happened happening writes \
    written writing provides provided providing sits stands loses pays meets includes included including continues continued \
    continuing sets learns changes leads led leading understands watches follows stops creates speaks reads allows adds \
    spends grows opens walks wins offers remembers loves considers appears appeared appearing buys waits serves served \
    serving dies died dying sends expects builds stays falls fell falling cuts reaches reached reaching kills killed killing \
    remains remained remaining suggests raises raised raising passes passed passing sells sold selling requires reports \
    decides pulls \
    able about above accept according account across act action activity actually add address administration admit adult \
    affect after again against age agency agent ago agree agreement ahead air all allow almost alone along already also \
    although always american among amount analysis and animal another answer any anyone anything appear apply approach area \
    argue arm around arrive art article artist as ask assume at attack attention attorney audience author authority \
    available avoid away baby back bad bag ball bank bar base be beat beautiful because become bed before begin behavior \
    behind believe benefit best better between beyond big bill billion bit black blood blue board body book born both box \
    boy break bring brother budget build building business but buy by call camera campaign can cancer candidate capital car \
    card care career carry case catch cause cell center central century certain certainly chair challenge chance change \
    character charge check child choice choose church citizen city civil claim class clear clearly close coach cold \
    collection college color come commercial common community company compare computer concern condition conference congress \
    consider consumer contain continue control cost could country couple course court cover create crime cultural culture \
    cup current customer cut dark data daughter day dead deal death debate decade decide decision deep defense degree \
    democrat democratic describe design despite detail determine develop development die difference different difficult \
    dinner direction director discover discuss discussion disease do doctor dog door down draw dream drive drop drug during \
    each early east easy eat economic economy edge education effect effort eight either election else employee end energy \
    enjoy enough enter entire environment environmental especially establish even evening event ever every everybody \
    everyone everything evidence exactly example executive exist expect experience expert explain eye face fact factor fail \
    fall family far fast father fear federal feel feeling few field fight figure fill film final finally financial find fine \
    finger finish fire firm first fish five floor fly focus follow food foot for force foreign forget form former forward \
    four free friend from front full fund future game garden gas general generation get girl give glass go goal good \
    government great green ground group grow growth guess gun guy hair half hand hang happen happy hard have he head health \
    hear heart heat heavy help her here herself high him himself his history hit hold home hope hospital hot hotel hour \
    house how however huge human hundred husband idea identify if image imagine impact important improve in include \
    including increase indeed indicate individual industry information inside instead institution interest interesting \
    international interview into investment involve issue it item its itself job join just keep key kid kill kind kitchen \
    know knowledge land language large last late later laugh law lawyer lay lead leader learn least leave left leg legal \
    less let letter level lie life light like likely line list listen little live local long look lose loss lot love low \
    machine magazine main maintain major majority make man manage management manager many market marriage material matter \
    may maybe me mean measure media medical meet meeting member memory mention message method middle might military million \
    mind minute miss mission model modern moment money month more morning most mother mouth move movement movie mr mrs much \
    music must my myself name nation national natural nature near nearly necessary need network never new news newspaper \
    next nice night no none nor north not note nothing notice now number occur of off offer office officer official often oh \
    oil ok old on once one only onto open operation opportunity option or order organization other others our out outside \
    over own owner page pain painting paper parent part participant particular particularly partner party pass past patient \
    pattern pay peace people per perform performance perhaps period person personal phone physical pick picture piece place \
    plan plant play player pm point police policy political politics poor popular population position positive possible power \
    practice prepare present president pressure pretty prevent price private probably problem process produce product \
    production professional professor program project property protect prove provide public pull purpose push put quality \
    question quickly quite race radio raise range rate rather reach read ready real reality realize really reason receive \
    recent recently recognize record red reduce reflect region relate relationship religious remain remember remove report \
    represent republican require research resource respond response responsibility rest result return reveal rich right rise \
    risk road rock role room rule run safe same save say scene school science scientist score sea season seat second section \
    security see seek seem sell send senior sense series serious serve service set seven several sex sexual shake share she \
    shoot short shot should shoulder show side sign significant similar simple simply since sing single sister sit site \
    situation six size skill skin small smile so social society soldier some somebody someone something sometimes son song \
    soon sort sound source south southern space speak special specific speech spend sport spring staff stage stand standard \
    star start state statement station stay step still stock stop store story strategy street strong structure student study \
    stuff style subject success successful such suddenly suffer suggest summer support sure surface system table take talk \
    task tax teach teacher team technology television tell ten tend term test than thank that the their them themselves then \
    theory there these they thing think third this those though thought thousand threat three through throughout throw thus \
    time to today together tonight too top total tough toward town trade traditional training travel treat treatment tree \
    trial trip trouble true truth try turn tv two type under understand unit until up upon us use usually value various very \
    victim view violence visit voice vote wait walk wall want war watch water way we weapon wear week weight well west \
    western what whatever when where whether which while white who whole whom whose why wide wife will win wind window wish \
    with within without woman wonder word work worker world worry would write writer wrong yard yeah year yes yet you young \
    your yourself \
    afternoon airport alarm album alcohol alert alive alley allow almost alone aloud alpha already alter alternative \
    amazing ambition ambulance amount amuse ancient angel anger angle angry ankle announce annoy annual another answer ant \
    anxiety anxious anyway anywhere apart apartment apologize app appeal appear apple apply appoint approach approve april \
    arch architect archive area argue argument arm army around arrange arrest arrive arrow art article artificial artist \
    ashamed aside ask asleep aspect assault assert assess asset assign assist associate assume assure athlete atmosphere \
    atom attach attack attempt attend attention attitude attorney attract attribute auction audience audio audit august aunt \
    author authority auto automatic autumn available avenue average avoid awake award aware awesome awful awkward axis \
    baby bachelor back background backup bacon badge bag bake balance balcony bald ball ballet balloon ballot banana band \
    bang bank banner bar bare bargain bark barn barrel barrier base baseball basic basin basis basket basketball bat bath \
    bathroom battery battle bay beach beam bean bear beard beast beat beauty because become bed bedroom bee beef beer before \
    beg begin behalf behave behavior behind belief believe bell belong below belt bench bend beneath benefit berry beside \
    best bet betray better between beyond bias bicycle bid big bike bill bin bind biology bird birth birthday biscuit bit \
    bite bitter black blade blame blank blanket blast blaze bleed blend bless blind blink block blog blond blood bloom \
    blossom blow blue bluff blunt blur blush board boast boat body boil bold bolt bomb bond bone bonus book boom boost boot \
    booth border bore boring born borrow boss both bother bottle bottom bounce bound bow bowl box boy bracket brain brake \
    branch brand brass brave bread break breakfast breast breath breathe breed breeze brew brick bride bridge brief bright \
    brilliant bring broad broadcast broccoli broken bronze brook broom brother brown browse bruise brush bubble buck bucket \
    buckle bud buddy budget buffalo buffer bug build bulb bulk bull bullet bully bump bunch bundle bunny burden bureau \
    burger burn burst bury bus bush business busy butcher butter butterfly button buy buzz bye cab cabin cabinet cable cafe \
    cage cake calculate calendar calf call calm camel camera camp campaign campus can canal cancel cancer candidate candle \
    candy cane cannon canoe canvas canyon cap capable capacity cape capital captain capture car carbon card care career \
    careful careless cargo carpet carrot carry cart carve case cash casino cast castle casual cat catalog catch category \
    cattle cause caution cave cease ceiling celebrate celebrity cell cellar cement census cent center central century \
    ceramic cereal ceremony certain chain chair chalk challenge chamber champion chance change channel chaos chapter \
    character charge charity charm chart chase chat cheap cheat check cheek cheer cheese chef chemical chemistry cherry \
    chess chest chew chick chicken chief child childhood chili chill chimney chin chip chocolate choice choir choke choose \
    chop chord chorus chosen chrome chronic chunk church cider cigar cinema circle circuit circular circulate circumstance \
    circus cite citizen city civil claim clamp clan clap clarify clarity clash clasp class classic classify clause claw clay \
    clean clear clerk clever click client cliff climate climb cling clinic clip cloak clock clone close closet cloth cloud \
    clown club clue clump clumsy cluster clutch coach coal coast coat code coffee coil coin coincide cold collapse collar \
    colleague collect college collide colonial colony color column comb combat combine come comedy comfort comic command \
    comment commerce commercial commission commit committee common communicate community compact company compare compass \
    compel compete compile complain complete complex comply component compose compound comprehensive compress compromise \
    compute computer conceal concede conceive concentrate concept concern concert conclude concrete condemn condition \
    conduct cone confer confess confidence confident confirm conflict conform confront confuse congress connect conscious \
    consensus consent consequence conservative consider consist console constant constitute construct consult consume \
    contact contain contaminate contemplate contemporary content contest context continent continue contract contrast \
    contribute control controversy convenience convenient convention conversation convert convey convict convince cook \
    cookie cool cooperate coordinate cop cope copper copy coral cord core corn corner corporate corporation correct \
    correspond corridor corrupt cost costume cozy cottage cotton couch cough could council counsel count counter country \
    county couple courage course court cousin cover cow coward crack cradle craft cram crane crash crate crawl crazy cream \
    create creature credit creek creep crew cricket crime criminal crisp critic criticism criticize crop cross crow crowd \
    crown crucial crude cruel cruise crumb crumble crunch crush crust cry crystal cube cucumber cue cuff culture cunning cup \
    cupboard curb cure curiosity curious curl currency current curriculum curry curse curtain curve cushion custom customer \
    cut cute cycle dad daily dairy dam damage damp dance danger dangerous dare dark darling dart dash data database date \
    daughter dawn day dead deaf deal dealer dean dear death debate debris debt decade decay decent decide decision deck \
    declare decline decorate decrease dedicate deed deem deep deer defeat defect defend defense deficit define definite \
    definitely definition defy degree delay delegate delete deliberate delicate delicious delight deliver delivery demand \
    democracy democrat demonstrate denial dense dent dental deny depart department departure depend deposit depress depth \
    deputy derive descend describe desert deserve design desire desk despair desperate despite dessert destination destroy \
    destruction detail detect detective detector determine develop device devil devise devote diagram dial dialogue diamond \
    diaper diary dice dictate dictation dictionary die diet differ difference different difficult difficulty dig digest \
    digital dignity dilemma dilute dim dime dimension diminish dine dinner dip diploma direct direction directly director \
    dirt dirty disable disagree disappear disappoint disaster disc discard discipline disclose disco discount discourage \
    discover discovery discrete discuss discussion disease disguise disgust dish disk dislike dismiss disorder dispatch \
    display dispose dispute disrupt dissolve distance distant distinct distinguish distort distract distress distribute \
    district disturb ditch dive diverse divide divine division divorce dizzy do dock doctor doctrine document dodge dog \
    doll dollar dolphin domain dome domestic dominant dominate donate done donkey donor doom door dose dot double doubt \
    dough dove down download downtown dozen draft drag dragon drain drama dramatic drape draw drawer drawing dread dream \
    dress drift drill drink drip drive driver drop drought drown drug drum drunk dry duck due duel duke dull dumb dump dune \
    dung dungeon duplicate durable duration during dusk dust duty dwarf dwell dye dynamic eager eagle ear early earn earth \
    ease east eastern easy eat echo eclipse ecology economic economy ecosystem edge edit edition editor educate education \
    effect effective efficiency efficient effort egg ego eight either elaborate elbow elder elect election electric \
    electrical electricity electron electronic elegant element elementary elephant elevate elevator eleven eligible \
    eliminate elite else elsewhere email embark embarrass embassy embed embrace emerge emergency emotion emotional emphasis \
    emphasize empire employ employee employer employment empty enable enact enclose encounter encourage end endeavor ending \
    endless endorse endure enemy energy enforce engage engine engineer enhance enjoy enormous enough enrich enroll ensure \
    enter enterprise entertain enthusiasm entire entitle entity entrance entry envelope environment envy episode equal \
    equality equation equip equipment equivalent era erase erect erode error erupt escape escort especially essay essence \
    essential establish estate estimate eternal ethic ethnic evacuate evade evaluate evaporate eve even evening event \
    eventually ever every everybody everyday everyone everything everywhere evidence evil evoke evolve exact exactly \
    exaggerate exam examine example exceed excel excellent except exception excess exchange excite excited excitement \
    exclude exclusive excuse execute executive exercise exhaust exhibit exile exist existence exit exotic expand expect \
    expectation expedition expel expend expense expensive experience experiment expert explain explanation explicit explode \
    exploit explore explosion export expose express expression extend extension extensive extent exterior external extra \
    extract extraordinary extreme eye eyebrow fabric face facility fact factor factory faculty fade fail failure faint fair \
    fairly fairy faith fake fall false fame familiar family famous fan fancy fantastic fantasy far fare farm farmer farther \
    fascinate fashion fast fasten fat fatal fate father fatigue fault favor favorite fax fear feast feat feather feature \
    february federal fee feed feedback feel feeling fellow female fence ferry festival fetch fever few fiber fiction field \
    fierce fifteen fifth fifty fig fight figure file fill film filter final finally finance financial find fine finger \
    finish finite fire firm first fiscal fish fist fit five fix fixture flag flame flank flap flare flash flask flat flavor \
    flaw flee fleet flesh flex flexible flick flight fling flip flirt float flock flood floor flop flora flourish flow \
    flower flu fluctuate fluent fluid flush flute flutter fly foam focus fog foil fold folk follow fond food fool foot \
    football footage forbid force forecast forehead foreign forest forever forge forget forgive fork form formal format \
    formation former formula fort forth fortune forty forum forward fossil foster foul found foundation founder fountain \
    four fourteen fourth fox fraction fragile fragment frame framework franchise frank fraud free freedom freeze freight \
    french frequency frequent fresh friction friday fridge friend friendly friendship fright frighten frog from front frost \
    frown frozen fruit frustrate fry fuel fulfill full fully fun function fund fundamental funeral funny fur furnace furnish \
    furniture further fury fuse fusion fuss future gadget gain galaxy gallery gallon gamble game gang gap garage garbage \
    garden garlic garment gas gasp gate gather gauge gaze gear gel gem gender gene general generally generate generation \
    generous genetic genius gentle genuine geography geometry germ gesture get ghost giant gift giggle ginger giraffe girl \
    give glad glance glare glass gleam glide glimpse glitter global globe gloom glory gloss glove glow glue goal goat god \
    gold golden golf gone good goodbye goods goose gorgeous gossip got govern government governor grab grace graceful grade \
    gradual graduate grain gram grammar grand grandfather grandmother grant grape graph grasp grass grateful grave gravel \
    gravity gray graze grease great greed greedy green greet grief grill grim grin grind grip groan grocery groom groove \
    gross ground group grove grow growth guarantee guard guess guest guidance guide guild guilt guilty guitar gulf gull gum \
    gun guru gust gut guy gym habit habitat hack hail hair half hall halt ham hammer hamper hand handful handle handsome \
    handy hang happen happy harass harbor hard hardly hardware harm harmony harness harsh harvest haste hasty hat hatch \
    hate haul haunt have haven hawk hay hazard he head headache headline headquarters heal health healthy heap hear hearing \
    heart heat heaven heavy hedge heel height heir helicopter hell hello helmet help helpful hemisphere hen hence her herb \
    herd here heritage hero heroic herself hesitate hey hidden hide high highlight highway hike hill him himself hint hip \
    hire his historian historic historical history hit hive hobby hockey hold hole holiday hollow holy home homework honest \
    honey honor hood hoof hook hoop hop hope horizon horizontal horn horrible horror horse hose hospital host hostage \
    hostile hot hotel hour house household hover how however howl hub hug huge hull hum human humble humid humor hump \
    hundred hunger hungry hunt hunter hurdle hurl hurricane hurry hurt husband hush hut hybrid hymn hypothesis ice icon \
    idea ideal identical identify identity ideology idiom idiot idle idol if ignite ignore ill illegal illness illusion \
    illustrate image imaginary imagination imagine imitate immediate immediately immense immune impact impair impart \
    impatient impel implement imply import importance important impose impossible impress impression impressive improve \
    improvement impulse in incentive incident include income incorporate increase incredible indeed index indicate \
    indication indicator indigenous individual indoor induce indulge industrial industry inevitable infant infect infection \
    infer inferior infinite inflation influence inform informal information infrared infrastructure ingredient inhabit \
    inherit initial initially initiate initiative inject injure injury ink inland inn inner innocent innovate innovation \
    input inquire inquiry insect insert inside insight insist inspect inspection inspire install installation instance \
    instant instantly instead instinct institute institution instruct instruction instructor instrument insufficient insult \
    insurance insure intact integrate integrity intellect intellectual intelligence intelligent intend intense intensity \
    intent intention interact interaction interest interesting interface interfere interior intermediate internal \
    international internet interpret interrupt interval intervene interview intimate into introduce introduction invade \
    invalid invasion invent invention inventory invest investigate investigation investment investor invisible invite \
    involve inward iron irony irregular irrelevant island isolate issue it item its itself ivory jacket jade jail jam \
    january jar jaw jazz jealous jeans jelly jerk jersey jet jewel jewelry job jockey jog join joint joke jolly journal \
    journalist journey joy joyful judge judgment judicial jug juice juicy july jump junction june jungle junior junk jury \
    just justice justify juvenile keen keep keeper kernel kettle key keyboard kick kid kidnap kidney kill killer kilogram \
    kilometer kin kind kindle kindly kindness king kingdom kiss kit kitchen kite kitten knee kneel knife knight knit knob \
    knock knot know knowledge known lab label labor laboratory lace lack lad ladder lady lag lake lamb lame lamp lance land \
    landing landlord landmark landscape lane language lantern lap laptop large largely laser lash last late lately later \
    latest latin latter laugh laughter launch laundry lava law lawn lawsuit lawyer lay layer layout lazy lead leader \
    leadership leaf league leak lean leap learn learning lease least leather leave lecture ledge left leg legacy legal \
    legend legislation legitimate leisure lemon lend length lens leopard less lesson lest let lethal letter level lever \
    levy liable liar liberal liberty library license lick lid lie lieutenant life lifetime lift light lightning like likely \
    likewise limb lime limit limitation limp line linear linen liner linger link lion lip liquid liquor list listen liter \
    literal literally literary literature little live lively liver living lizard load loaf loan lobby local locate location \
    lock locker lodge loft log logic logical logo lonely long look loop loose loot lord lose loss lost lot lotion loud \
    lounge love lovely lover low lower loyal loyalty luck lucky luggage lumber lump lunar lunch lung lure lush luxury \
    lyric machine mad madam magazine magic magical magnet magnetic magnificent magnify magnitude maid mail mailbox main \
    mainly mainstream maintain maintenance maize major majority make maker makeup male mall mama mammal man manage \
    management manager mandate maneuver mango manifest manipulate mankind manner mansion manual manufacture manuscript many \
    map maple marathon marble march margin marine mark marker market marketing marriage married marry marsh marshal martial \
    marvel marvelous mask mass massacre massive mast master mat match mate material maternal math mathematics matrix matter \
    mature maximum may maybe mayor maze me meadow meal mean meaning meanwhile measure meat mechanic mechanical mechanism \
    medal media mediate medical medication medicine medieval medium meet meeting melody melon melt member membership memo \
    memorial memory menace mend mental mention mentor menu merchandise merchant mercy mere merely merge merit merry mesh \
    mess message messenger metal metaphor meter method metric metro metropolitan mice micro microphone microscope microwave \
    midday middle midnight midst might mighty migrate mild mile military milk mill million mimic mind mine mineral mingle \
    mini miniature minimal minimize minimum minister ministry minor minority mint minus minute miracle mirror misery miss \
    missile missing mission mist mistake mix mixture moan mob mobile mobility mock mode model moderate modern modest modify \
    module moist moisture mold molecule mom moment momentum monday money monitor monkey monster month monthly monument mood \
    moon moor mop moral morality more moreover morning mortal mortar mosaic mosque mosquito moss most mostly motel mother \
    motion motivate motivation motive motor motorcycle mount mountain mourn mouse mouth move movement movie mow much mud \
    muffin mug mule multiple multiply multitude mum mumble mummy munch municipal murder murmur muscle museum mushroom music \
    musical musician must mustard mute mutter mutual my myself mystery mystic myth nail naive naked name nap napkin narrate \
    narrative narrow nasty nation national native natural nature naval navigate navigation navy near nearby nearly neat \
    necessarily necessary neck necklace need needle negative neglect negotiate negotiation neighbor neighborhood neither \
    nephew nerve nervous nest net network neutral never nevertheless new newly news newsletter newspaper next nice nickel \
    nickname niece night nightmare nine nineteen ninety ninth nitrogen no noble nobody nod noise noisy nomads nominate \
    nomination none nonetheless nonsense noodle noon nor norm normal normally north northern nose not notable note notebook \
    nothing notice notify notion noun nourish novel novelty november now nowadays nowhere nuclear nude nuisance numb number \
    numerical numerous nun nurse nursery nut nutrition nylon oak oar oasis oat oath obey object objection objective oblige \
    obscure observe observer obsess obstacle obtain obvious obviously occasion occasional occupy occur ocean october odd \
    odds odor of off offend offense offensive offer office officer official offset often oh oil okay old olive olympic \
    omega omit on once one oneself ongoing onion online only onto open opening opera operate operation operator opinion \
    opponent opportunity oppose opposite opposition opt optic optical optimal optimism optimistic option or oral orange \
    orbit orchard orchestra order ordinary ore organ organic organism organization organize orient origin original ornament \
    orphan orthodox other otherwise ought ounce our ours ourselves out outbreak outcome outdoor outer outfit outing outlet \
    outline outlook output outrage outset outside oval oven over overall overcome overflow overhead overlap overlook \
    overnight oversee overtake overthrow overtime overwhelm owe owl own owner ownership ox oxygen oyster ozone pace pack \
    package packet pact pad paddle page paid pail pain painful paint painter painting pair palace pale palm pan pancake \
    panda panel panic panorama pant pants papa paper parade paradise paradox paragraph parallel paralyze parameter parcel \
    pardon parent park parking parliament parlor parrot part partial partially participant participate particle particular \
    particularly partly partner partnership party pass passage passenger passion passive passport past pasta paste pastime \
    pastor pastry pasture pat patch patent path patience patient patio patrol patron pattern pause pave paw pay payment pea \
    peace peaceful peach peak peanut pear pearl peasant pebble pecan peculiar pedal pedestrian peek peel peep peer peg \
    pelican pen penalty pencil pending penetrate penguin peninsula penny pension people pepper per perceive percent \
    percentage perception perch perfect perfectly perform performance perfume perhaps peril period periodic peripheral \
    perish permanent permission permit perpendicular perpetual perplex persist person personal personality personally \
    personnel perspective persuade persuasion pest pet petal petition petrol petty phantom pharmacy phase pheasant \
    phenomenon philosopher philosophy phone photo photograph photographer phrase physical physician physics piano pick \
    pickle picnic picture pie piece pier pierce pig pigeon pike pile pill pillar pillow pilot pimp pin pinch pine pineapple \
    pink pint pioneer pious pipe pirate pistol pit pitch pitcher pity pivot pixel pizza place plague plain plan plane planet \
    plank plant plantation plaque plasma plaster plastic plate plateau platform platinum plausible play player playground \
    plea plead pleasant please pleasure pledge plenty plight plot plow pluck plug plum plumb plumber plume plump plunge \
    plural plus plush pocket pod poem poet poetic poetry point poison poke polar pole police policy polish polite political \
    politician politics poll pollen pollute pollution polo pond ponder pony pool poor pop popcorn pope popular popularity \
    populate population porch pore pork port portable portal porter portion portrait portray pose position positive possess \
    possession possibility possible possibly post postage postal postcard poster postpone posture pot potato potent \
    potential pottery pouch poultry pound pour poverty powder power powerful practical practice praise pray prayer preach \
    precaution precede precedent precious precise precision predator predecessor predict prediction predominant prefer \
    preference prefix pregnant prejudice preliminary premier premise premium prepare prescribe prescription presence present \
    presentation preserve preside president press pressure presumably presume pretend pretty prevail prevent previous \
    previously prey price pride priest primary prime primitive prince princess principal principle print printer prior \
    priority prism prison prisoner privacy private privilege prize pro probability probable probably probe problem procedure \
    proceed process proclaim produce producer product production productive profession professional professor profile profit \
    profound program progress prohibit project prominent promise promote prompt prone pronounce proof prop propaganda \
    proper properly property prophecy prophet proportion proposal propose proposition prosecute prospect prosper prosperity \
    protect protection protein protest protocol proud prove provide province provision provoke proxy prudent prune pub \
    public publication publicity publish publisher pudding puddle puff pull pulp pulse pump pumpkin punch punctual punish \
    punishment pupil puppet puppy purchase pure purple purpose purse pursue pursuit push put puzzle pyramid python quail \
    quake qualify quality quantity quantum quarrel quart quarter quartz queen queer quench query quest question queue \
    quick quickly quiet quietly quilt quit quite quiver quiz quota quote rabbit race racial rack radar radiant radiate \
    radiation radical radio radish radius raffle raft rag rage raid rail railroad railway rain rainbow raise rake rally ram \
    ramble ramp ranch random range rank ransom rap rapid rapidly rare rarely rash rat rate rather ratio rational rattle raw \
    ray razor reach react reaction read reader readily reading ready real realism realistic reality realize really realm \
    reap rear reason reasonable rebel rebellion rebuild recall receipt receive receiver recent recently reception recipe \
    recipient reciprocal recite reckless reckon reclaim recognize recommend recommendation reconcile record recover recovery \
    recreation recruit rectangle recur recycle red redeem reduce reduction reed reef reel refer referee reference refine \
    reflect reflection reform refrain refresh refrigerator refuge refugee refund refuse refute regain regard regardless \
    regime region regional register regret regular regularly regulate regulation rehearsal rehearse reign reinforce reject \
    rejoice relate relation relationship relative relax relay release relevant reliable relief relieve religion religious \
    reluctant rely remain remainder remark remarkable remedy remember remind remote removal remove render renew rent \
    repair repeat repel repent replace reply report represent representative reproduce republic republican reputation \
    request require requirement rescue research resemble resent reserve reservoir reside residence resident residual resign \
    resist resistance resolve resort resource respect respective respond response responsibility responsible rest restaurant \
    restore restrain restrict result resume retail retain retire retreat retrieve return reveal revenge revenue reverse \
    review revise revival revive revolt revolution revolutionary revolve reward rhetoric rhythm rib ribbon rice rich rid \
    riddle ride rider ridge ridicule ridiculous rifle right rigid rigor rim ring rinse riot rip ripe ripple rise risk \
    ritual rival river road roam roar roast rob robber robe robot robust rock rocket rod rodeo rogue role roll romance \
    romantic roof rook room rooster root rope rose rot rotate rotten rough round route routine row royal rub rubber rubbish \
    ruby rude rug ruin rule ruler rumble rumor run runner runway rural rush rust rustic ruthless sack sacred sacrifice sad \
    saddle safe safety saga sage sail sailor saint sake salad salary sale salmon salon salt salute salvage same sample \
    sanction sanctuary sand sandal sandwich sane sanity sap sapphire sarcasm sardine sash satin satire satisfaction satisfy \
    saturday sauce saucer sausage savage save saving savior saw say scale scalp scam scan scandal scar scarce scare scarf \
    scatter scenario scene scent schedule scheme scholar scholarship school science scientific scientist scissors scoff \
    scold scoop scope scorch score scorn scorpion scout scowl scramble scrap scrape scratch scream screen screw script \
    scroll scrub scrutiny sculpture sea seal seam search season seat second secondary secret secretary section sector secure \
    security sedan seduce see seed seek seem segment seize seldom select selection self selfish sell seller semester semi \
    seminar senate senator send senior sensation sense sensible sensitive sentence sentiment separate september sequel \
    sequence serene sergeant serial series serious seriously sermon serpent servant serve server service session set \
    setting settle settlement seven seventeen seventh seventy several severe sew sex sexual shabby shade shadow shaft \
    shake shall shallow sham shame shampoo shape share shark sharp shatter shave shawl she shear shed sheep sheer sheet \
    shelf shell shelter shepherd sheriff shield shift shimmer shin shine shingle shiny ship shirt shiver shock shoe shoot \
    shop shore short shortly shorts shot should shoulder shout shove shovel show shower shred shrewd shriek shrill shrimp \
    shrine shrink shrug shudder shuffle shun shut shutter shuttle shy sibling sick side siege sigh sight sign signal \
    signature significance significant silence silent silk silly silver similar similarly simple simplicity simplify simply \
    simulate simultaneous sin since sincere sing singer single singular sink sip sir siren sister sit site situate situation \
    six sixteen sixth sixty size skate skeleton sketch ski skid skill skillet skim skin skip skirt skull sky slab slack \
    slam slander slang slant slap slash slate slaughter slave sled sleek sleep sleeve slender slice slick slide slight \
    slightly slim slime sling slip slipper slit slogan slope slot slow slowly slug slum slumber slump slurp sly smack small \
    smart smash smear smell smile smirk smith smog smoke smooth smother smudge snack snag snail snake snap snare snarl \
    snatch sneak sneer sneeze sniff snip snob snoop snore snort snout snow snug so soak soap soar sob sober soccer social \
    society sock socket soda sodium sofa soft soften software soil solar sold soldier sole solely solemn solid solitary \
    solo solution solve somber some somebody somehow someone something sometime sometimes somewhat somewhere son song sonic \
    soon soothe sophisticated soprano sore sorrow sorry sort soul sound soup sour source south southern souvenir sovereign \
    sow space spade span spank spare spark sparkle sparrow sparse spasm spatial spawn speak speaker spear special \
    specialist specialize species specific specify specimen spectacle spectacular spectrum speculate speech speed spell \
    spend sphere spice spicy spider spike spill spin spinach spine spiral spirit spiritual spit spite splash spleen splendid \
    splice splinter split spoil spoke spokesman sponge sponsor spontaneous spoon sport spot spouse spout sprain sprawl \
    spray spread spree spring sprinkle sprint sprout spruce spur spurn spy squad squadron square squash squat squeak \
    squeal squeeze squid squint squirm squirrel squirt stab stability stable stack stadium staff stag stage stagger stain \
    stair stake stale stalk stall stamp stance stand standard staple star starch stare stark start startle starve state \
    statement static station stationary statistic statue status statute stay steady steak steal steam steel steep steer \
    stem stencil step stereo stereotype sterile stern stew stick sticker sticky stiff stifle stigma still stimulate sting \
    stink stint stir stitch stock stocking stomach stomp stone stool stoop stop storage store stork storm story stout stove \
    stow straight strain strait strand strange stranger strap strategic strategy straw strawberry stray streak stream \
    street strength strengthen stress stretch strict stride strike string strip stripe strive stroke stroll strong \
    structure struggle strum strut stub stubborn stuck stud student studio study stuff stumble stump stun stunt stupid \
    sturdy stutter style stylish subject submarine submit subordinate subscribe subsequent subsidy substance substantial \
    substitute subtle subtract suburb subway succeed success successful succession successive such suck sudden suddenly \
    sue suffer suffice sufficient sugar suggest suggestion suicide suit suitable suitcase suite sulfur sullen sultan sum \
    summarize summary summer summit summon sun sunday sunflower sunlight sunny sunrise sunset sunshine super superb \
    superficial superior supermarket supersede superstition supervise supper supplement supply support suppose suppress \
    supreme sure surely surf surface surge surgeon surgery surname surpass surplus surprise surrender surround survey \
    survival survive survivor suspect suspend suspicion sustain swallow swamp swan swap swarm sway swear sweat sweater \
    sweep sweet swell swerve swift swim swing swipe swirl switch swivel sword sworn syllable symbol symmetric symmetry \
    sympathy symphony symptom sync syndrome synonym syntax synthesis synthetic syrup system systematic tab table tablet \
    taboo tack tackle tact tactic tag tail tailor taint take tale talent talk tall tame tan tangle tank tap tape taper tar \
    target tariff tart task taste tasty tattoo taunt tavern tax taxi tea teach teacher team tear tease tech technical \
    technique technology teddy tedious teen teenager teeth telegram telegraph telephone telescope television tell temper \
    temperature temple tempo temporary tempt ten tenant tend tendency tender tennis tenor tense tension tent tenth term \
    terminal terminate terrace terrain terrible terrific terrify territory terror test testify testimony text textbook \
    texture than thank thankful thanks that thaw the theater theatre theft their theirs them theme themselves then theology \
    theoretical theory therapy there thereby therefore thermal thermometer these thesis they thick thief thigh thin thing \
    think third thirst thirsty thirteen thirty this thorn thorough those though thought thousand thrash thread threat \
    threaten three threshold thrift thrill thrive throat throb throne throng throttle through throughout throw thrust thud \
    thug thumb thump thunder thursday thus tick ticket tickle tidal tide tidy tie tier tiger tight tile till tilt timber \
    time timely timer timid tin tingle tinker tinkle tinsel tint tiny tip tiptoe tire tired tissue title to toad toast \
    tobacco today toddler toe together toil toilet token told tolerate toll tomato tomb tomorrow ton tone tongue tonight \
    too tool toot tooth top topic topple torch torment tornado torpedo torrent tortoise toss total touch tough tour tourism \
    tourist tournament tow toward towards towel tower town toxic toy trace track tract tractor trade trademark tradition \
    traditional traffic tragedy tragic trail trailer train trait traitor tram tramp trample trance tranquil transact \
    transfer transform transit transition translate transmission transmit transparent transplant transport trap trash \
    trauma travel tray tread treason treasure treat treatment treaty tree trek tremble tremendous trench trend trial tribe \
    tribunal tribute trick trickle tricycle tried trifle trigger trim trinity trio trip triple tripod triumph trivial \
    trolley troop trophy tropic tropical trot trouble trough troupe trousers trout truce truck trudge true truly trump \
    trumpet trunk trust truth try tub tube tuck tuesday tuft tug tulip tumble tummy tumor tuna tune tunnel turban turbine \
    turbulent turf turkey turmoil turn turnip turtle tusk tutor tuxedo tv twelve twenty twice twig twilight twin twine \
    twinkle twirl twist twitch twitter two type typical tyrant ugly ultimate umbrella umpire unable unanimous unaware \
    unbelievable uncertain uncle uncomfortable uncommon unconscious under undergo undergraduate underground underline \
    undermine underneath understand undertake undo undoubtedly uneasy unemployed unexpected unfair unfold unfortunate \
    unhappy uniform unify union unique unit unite unity universal universe university unjust unknown unless unlike unlikely \
    unlimited unload unlock unlucky unnecessary unpack unpleasant unpredictable unreal unreasonable unrelated unrest unsafe \
    unsure until unusual unwilling up update upgrade uphold upon upper upright uproar upset upside upstairs upstream upward \
    urban urge urgent us usage use used useful useless user usual usually utensil utility utilize utmost utter vacant \
    vacation vaccine vacuum vague vain vale valentine valid valley valuable value valve vampire van vanish vanity vapor \
    variable variant variation variety various varnish vary vase vast vat vault veal vector vegetable vegetarian vehicle \
    veil vein velocity velvet vendor veneer vengeance venom vent ventilate venture venue verb verbal verdict verge verify \
    versatile verse version versus vertical very vessel vest veteran veto via viable vibrant vibrate vibration vice \
    vicinity vicious victim victory video view viewer vigor Viking vile village villain vine vinegar vineyard vintage \
    violate violence violent violet violin viper viral virgin virtual virtue virus visa visible vision visit visitor visual \
    vital vitamin vivid vocal vocation vodka vogue voice void volcano volley volt voltage volume voluntary volunteer vomit \
    vote voter vouch vow vowel voyage vulgar vulnerable vulture wad waddle wade wafer waffle wag wage wager wagon waist \
    wait waiter waitress waive wake walk wall wallet wallow walnut walrus waltz wand wander wane want war ward warden \
    wardrobe ware warehouse warfare warm warmth warn warning warp warrant warrior wary wash wasp waste watch water \
    waterfall watermelon waterproof watt wave waver wax way weak weaken wealth wealthy weapon wear weary weather weave web \
    wed wedding wedge wednesday weed week weekday weekend weekly weep weigh weight weird welcome weld welfare well west \
    western wet whale wharf what whatever wheat wheel wheeze when whenever where whereas whereby wherever whether which \
    whiff while whim whine whip whir whirl whisk whisker whiskey whisper whistle white whittle who whoever whole wholesale \
    wholesome wholly whom whoop whose why wick wicked wide widen widespread widow width wield wife wig wiggle wild \
    wilderness wildlife will willing willow wilt win wince winch wind window windy wine wing wink winner winter wipe wire \
    wireless wisdom wise wish wisp wit witch with withdraw wither withhold within without witness witty wizard wobble woe \
    wok wolf woman womb wonder wonderful wont wood wooden woodpecker wool word work worker workshop world worm worn worry \
    worse worship worst worth worthy would wound woven wrap wrath wreak wreath wreck wren wrench wrestle wretch wriggle \
    wring wrinkle wrist write writer writhe wrong wrote wrought wry yacht yak yam yank yap yard yarn yawn yeah year yearly \
    yearn yeast yell yellow yelp yes yesterday yet yield yoga yogurt yoke yolk yonder you young youngster your yours \
    yourself youth zap zeal zebra zero zest zigzag zinc zip zipper zodiac zombie zone zoo zoom
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
}
