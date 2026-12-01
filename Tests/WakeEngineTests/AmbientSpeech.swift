enum AmbientSpeech {
    static let paragraphs: [String] = [
        "Good evening and welcome back. Tonight we have a full program for you, starting with the latest on the city budget, followed by a look at the weekend weather, and later an interview with the coach of the local football team about their surprising winning streak.",
        "Hey Mike, could you pass me the remote? I think the other channel has the match. Honestly, I have no idea why they keep showing replays of the same goal. Hey John, come and look at this, it is the third time they have shown it.",
        "In the kitchen today we are making a simple tomato soup. Start by chopping two onions and a clove of garlic, then let them soften in a little olive oil over a medium heat for about five minutes, stirring now and then.",
        "Hey Jeff, did you remember to call your mother back? She rang twice this afternoon. Oh, and hey Ray, the dog needs a walk before it gets dark, so please do not leave it until the last minute again.",
        "The stock market closed slightly higher today, led by technology shares, while oil prices fell for the second day in a row. Analysts say investors are waiting for next week's report on inflation before making any big moves.",
        "Hey everyone, thanks for tuning in to the show. Today we are talking about how to get a better night's sleep, why your phone might be keeping you awake, and three small habits that can make a real difference.",
        "Hey Tony, hey Don, are you two coming to the game on Saturday? We have got an extra ticket if Troy wants to come along. Let me know by Thursday so I can sort out the parking.",
        "And that brings us to the end of tonight's episode. Thank you for watching, have a good night, and we will see you again next week at the same time for another hour of news, sport and conversation.",
        "Hey, don't touch that, it's still hot. They got the oven wrong again, so the bread came out darker than I wanted. Hey, not now, I'm on the phone. Can you set the table instead?",
        "Go to our website, that's heydaily dot com, and click on the red dot in the corner. Hey, it really is that easy. They thought nobody would sign up, and now they have a waiting list.",
        "She wore a navy dress with white polka dots and a pair of old sneakers. Hey Dorothy, I said, you look great. She laughed and said the dress was a gift from her sister in Ottawa.",
        "Hey Doug, hey Todd, hey Scott, the meeting moved to three o'clock. Bring the slides and the budget numbers. Hey, what happened to the printer? It says there is a paper jam on tray two again.",
        "Okay, connect the dots on the worksheet to find the hidden animal. Hey, that's a giraffe. Now color it in and write your name at the top. Hey Dottie, you dropped your pencil.",
        "Hey, stop that. The cat is not a toy. Hey, look at that, it's snowing already. They said it would not start until tonight, but here it is, and the roads are going to be a mess.",
        "Welcome to the morning show. Hey there, early birds. Today we have a recipe for overnight oats, a chat with a local baker, and a quick look at the traffic, which is already backed up on the bridge.",
        "Hey Nora, hey Noah, dinner is ready. Wash your hands first please. Hey, did anyone feed the fish today? Max says he did, but I'm not sure I believe him after last week.",
        "The supernova was first spotted by an amateur astronomer in Nova Scotia. Hey, imagine seeing that through your own telescope. Astronomers say it is the brightest one recorded in more than a decade.",
        "Hey Trevor, can you grab the tray of cups from the kitchen? And hey Gray, the ice is in the freezer. Put the drinks on the table by the door so people can help themselves when they arrive.",
        "Hey Siri, no wait, I meant to text him. Hey Google, what's the weather? Ugh, none of these work when I want them to. Hey Dad, can you drive me to practice at six?",
        "Maximum effort, the coach kept saying. Hey Maxwell, keep your head up. They played a million drills that afternoon, and by the end nobody could feel their legs, but they won on Saturday.",
        "Hey, what's up? Not much, just watching the documentary about deep sea fish. Did you know some of them make their own light? Hey, that one looks like a lantern with teeth.",
        "Hey Dom, hey Bob, hey Tom, the pizza is here. Who ordered the one with pineapple? Hey, I don't judge, I'm just asking. Grab a plate, there are napkins on the counter next to the sink.",
        "Today's weather: a few showers this morning, clearing by noon, with a high of fifty two. Tonight, mostly cloudy and cold, with a low near thirty. Hey, bring a jacket if you're heading out late.",
        "Hey, did you see the email from Dana? She wants the report by Friday. Hey, I can't do Friday, I'm out at the dentist. Can we push it to Monday? Hey, let me check with her first.",
        "Hey buddy, hey pal, come here. Who's a good dog? Yes you are. Hey, drop it, drop the sock. Good boy. Hey Scout, sorry, I mean Spot, I keep mixing up the names of the neighbor's dogs.",
    ]
    static let voices = ["Samantha", "Daniel", "Karen", "Moira", "Rishi", "Tessa", "Eddy (English (US))", "Reed (English (UK))"]
    static var stream: [(voice: String, text: String)] {
        paragraphs.enumerated().flatMap { i, p in [(voices[i % voices.count], p), (voices[(i + 3) % voices.count], p)] }
    }
}
