.pragma library
// Bundled emoji: "<emoji> <keywords...>" per line; first keyword is the display name.
var DATA = [
"😀 grinning smile happy", "😃 smiley happy", "😄 smile grin", "😁 beaming grin", "😆 laughing squint", "😅 sweat smile relief", "🤣 rofl rolling laughing", "😂 joy tears laugh lol",
"🙂 slight smile", "🙃 upside down", "😉 wink", "😊 blush smiling eyes", "😍 heart eyes love", "🥰 smiling hearts love", "😘 kiss blow", "😗 kissing", "😜 tongue wink silly", "🤪 zany crazy",
"🤔 thinking hmm", "🤗 hug hugging", "🤩 star struck wow", "🥳 party partying celebrate", "😎 cool sunglasses", "🤓 nerd glasses", "😐 neutral", "😑 expressionless", "😶 no mouth silent",
"🙄 eye roll", "😏 smirk", "😥 sad relieved", "😮 open mouth surprised", "😴 sleeping zzz", "😌 relieved", "😔 pensive", "🤤 drooling", "😭 crying sob", "😢 cry tear sad", "😤 triumph huff",
"😠 angry", "😡 rage mad", "🤬 cursing swearing", "🤯 mind blown exploding head", "😳 flushed", "🥺 pleading puppy eyes", "😱 scream fear shock", "😨 fearful", "😰 anxious sweat", "💀 skull dead",
"☠️ skull crossbones", "🤮 vomit sick", "🤒 sick thermometer", "🤕 injured bandage", "🥵 hot", "🥶 cold freezing", "😇 angel halo innocent", "😈 devil smiling imp", "👿 angry devil", "🤡 clown",
"👻 ghost", "👽 alien", "🤖 robot", "💩 poop", "🙈 see no evil monkey", "🙉 hear no evil", "🙊 speak no evil", "🙏 pray thanks please folded hands", "👍 thumbs up like yes", "👎 thumbs down dislike no",
"👌 ok okay", "🤌 pinched fingers", "✌️ victory peace", "🤞 crossed fingers luck", "🤟 love you gesture", "🤘 rock horns", "👏 clap applause", "🙌 raised hands praise", "👐 open hands",
"💪 muscle strong flex biceps", "🫶 heart hands", "👋 wave hello hi bye", "🤝 handshake deal", "✍️ writing hand", "💅 nail polish", "👀 eyes look", "🧠 brain", "🫀 heart organ anatomical",
"👣 footprints", "👂 ear", "👃 nose", "👄 mouth lips", "👅 tongue", "👶 baby", "👦 boy", "👧 girl", "👨 man", "👩 woman", "👴 old man", "👵 old woman", "🧑‍💻 technologist developer coder",
"❤️ red heart love", "🧡 orange heart", "💛 yellow heart", "💚 green heart", "💙 blue heart", "💜 purple heart", "🖤 black heart", "🤍 white heart", "💔 broken heart", "💕 two hearts", "💞 revolving hearts",
"💯 hundred percent", "💥 collision boom", "💦 sweat droplets water", "💨 dash wind", "💤 sleep zzz", "💬 speech bubble chat", "💭 thought bubble", "🔥 fire hot lit flame", "✨ sparkles shine",
"⭐ star", "🌟 glowing star", "💫 dizzy star", "⚡ lightning zap bolt", "☀️ sun sunny", "🌤 sun cloud", "☁️ cloud", "🌧 rain cloud", "⛈ thunderstorm", "❄️ snowflake snow", "🌈 rainbow",
"🌙 moon crescent night", "🌍 earth globe europe africa", "🌎 earth americas", "🌏 earth asia", "🌊 wave ocean water", "🌸 cherry blossom flower", "🌹 rose flower", "🌻 sunflower", "🌲 evergreen tree",
"🌳 tree", "🌴 palm tree", "🌵 cactus", "🍀 four leaf clover luck", "🍁 maple leaf autumn", "🍄 mushroom", "🎉 party popper tada celebrate", "🎊 confetti ball", "🎁 gift present", "🎂 birthday cake",
"🍰 cake shortcake", "🍕 pizza", "🍔 hamburger burger", "🍟 fries", "🌭 hot dog", "🌮 taco", "🌯 burrito", "🍣 sushi", "🍜 ramen noodles", "🍝 spaghetti pasta", "🍎 apple red", "🍏 green apple",
"🍌 banana", "🍇 grapes", "🍓 strawberry", "🍒 cherries", "🍑 peach", "🍍 pineapple", "🥑 avocado", "🍅 tomato", "🥕 carrot", "🌽 corn", "🥐 croissant", "🍞 bread", "🧀 cheese", "🥚 egg",
"🍳 cooking frying pan", "🍿 popcorn", "🍩 donut", "🍪 cookie", "🍫 chocolate", "🍦 ice cream", "☕ coffee hot beverage", "🍵 tea", "🍺 beer", "🍻 beers cheers", "🍷 wine", "🥂 champagne cheers toast",
"🍸 cocktail", "🥤 cup straw soda", "🐶 dog", "🐱 cat", "🐭 mouse", "🐹 hamster", "🐰 rabbit bunny", "🦊 fox", "🐻 bear", "🐼 panda", "🐨 koala", "🐯 tiger", "🦁 lion", "🐮 cow", "🐷 pig",
"🐸 frog", "🐵 monkey", "🐔 chicken", "🐧 penguin", "🐦 bird", "🦆 duck", "🦉 owl", "🦅 eagle", "🐺 wolf", "🐴 horse", "🦄 unicorn", "🐝 bee", "🐛 bug caterpillar", "🦋 butterfly", "🐌 snail",
"🐞 ladybug beetle", "🐜 ant", "🕷 spider", "🐢 turtle", "🐍 snake", "🐙 octopus", "🦀 crab", "🐠 fish tropical", "🐬 dolphin", "🐳 whale", "🦈 shark", "🐘 elephant", "🦒 giraffe", "🐪 camel",
"⚽ soccer football", "🏀 basketball", "🏈 american football", "⚾ baseball", "🎾 tennis", "🏐 volleyball", "🏓 ping pong", "🎱 pool billiards 8 ball", "🎯 dart bullseye target", "🎮 video game controller",
"🕹 joystick", "🎲 dice", "♟ chess pawn", "🧩 puzzle piece", "🎸 guitar", "🎹 piano keyboard", "🥁 drum", "🎧 headphones", "🎤 microphone", "🎵 musical note", "🎬 clapper movie", "📷 camera",
"🚗 car automobile", "🚕 taxi", "🚌 bus", "🏎 race car", "🚓 police car", "🚑 ambulance", "🚒 fire engine", "🚲 bicycle bike", "🛴 scooter", "🚀 rocket launch", "✈️ airplane plane", "🚁 helicopter",
"🚂 train locomotive", "🚢 ship", "⛵ sailboat", "🏠 house home", "🏢 office building", "🏥 hospital", "🏫 school", "🏰 castle", "🗽 statue of liberty", "🗼 tokyo tower", "⛰ mountain", "🏖 beach",
"⌚ watch", "📱 phone mobile", "💻 laptop computer", "🖥 desktop computer", "⌨️ keyboard", "🖱 mouse computer", "💾 floppy disk save", "💿 cd disc", "📀 dvd", "🔋 battery", "🔌 plug electric",
"💡 light bulb idea", "🔦 flashlight", "📺 tv television", "📻 radio", "☎️ telephone", "📞 phone receiver", "📧 email", "✉️ envelope mail", "📦 package box", "📌 pushpin pin", "📎 paperclip",
"📝 memo note pencil", "📖 book open", "📚 books", "📅 calendar", "📆 tear off calendar", "📈 chart up increasing", "📉 chart down decreasing", "📊 bar chart", "📋 clipboard", "🔍 magnifying glass search",
"🔒 lock locked", "🔓 unlock unlocked", "🔑 key", "🔨 hammer", "🔧 wrench", "⚙️ gear settings", "🧰 toolbox", "🧲 magnet", "💣 bomb", "🔪 knife", "🛡 shield", "💎 gem diamond", "💰 money bag",
"💵 dollar banknote cash", "💳 credit card", "🏆 trophy winner", "🥇 gold medal first", "🥈 silver medal second", "🥉 bronze medal third", "🎖 military medal", "🚩 flag red triangular",
"🏁 checkered flag finish", "🏳️‍🌈 rainbow flag pride", "✅ check mark green done", "☑️ check box", "✔️ check mark heavy", "❌ cross mark x no", "❎ cross mark button", "⭕ circle red",
"❗ exclamation mark", "❓ question mark", "⚠️ warning", "🚫 prohibited no entry", "⛔ no entry", "🛑 stop sign", "ℹ️ information", "➕ plus", "➖ minus", "➗ divide", "✖️ multiply times",
"➡️ right arrow", "⬅️ left arrow", "⬆️ up arrow", "⬇️ down arrow", "↩️ return arrow", "🔄 refresh counterclockwise arrows", "🔁 repeat", "🔀 shuffle", "▶️ play", "⏸ pause", "⏹ stop", "⏩ fast forward",
"🔔 bell notification", "🔕 bell off mute", "🔊 speaker loud", "🔇 muted speaker", "🔗 link chain", "🏷 label tag", "🧹 broom clean", "🗑 wastebasket trash delete", "🪄 magic wand", "🛠 hammer wrench tools",
"🇺🇸 flag united states usa", "🇬🇧 flag united kingdom uk", "🇪🇺 flag european union eu", "🇩🇪 flag germany", "🇫🇷 flag france", "🇯🇵 flag japan", "🇨🇳 flag china", "🇧🇷 flag brazil", "🇵🇹 flag portugal",
"🇪🇸 flag spain", "🇮🇹 flag italy", "🇨🇦 flag canada", "🇺🇦 flag ukraine", "🇵🇱 flag poland", "🇷🇺 flag russia", "🇮🇳 flag india", "🇰🇷 flag south korea", "🇦🇺 flag australia",
"¯\\_(ツ)_/¯ shrug shruggie", "™️ trademark", "©️ copyright", "®️ registered", "° degree sign", "€ euro sign", "£ pound sign",
"→ right arrow unicode", "← left arrow unicode", "≠ not equal", "≈ approximately", "≤ less equal", "≥ greater equal", "∞ infinity", "× multiplication", "÷ division", "± plus minus", "µ micro", "π pi", "λ lambda", "Ω omega"
].map(function (l) { var sp = l.indexOf(" "); return { e: l.slice(0, sp), k: l.slice(sp + 1) } })


// -> [{emoji, name}] (best first, max n)
function search(q, n) {
    q = String(q).toLowerCase().trim()
    if (!q) return []
    var out = []
    DATA.forEach(function (d) {
        var w = d.k.split(" "), score = 0
        if (w[0] === q) score = 4
        else if (w.indexOf(q) >= 0) score = 3
        else if (w[0].indexOf(q) === 0) score = 2
        else if (d.k.indexOf(q) >= 0) score = 1
        if (score) out.push({ emoji: d.e, name: w[0] === "flag" ? d.k : d.k.split(" ").slice(0, 3).join(" "), score: score })
    })
    out.sort(function (a, b) { return b.score - a.score })
    return out.slice(0, n || 8)
}

if (typeof module !== "undefined") module.exports = { search: search, count: DATA.length }
