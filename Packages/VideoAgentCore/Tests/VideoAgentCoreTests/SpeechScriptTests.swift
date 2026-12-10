import Testing
import Foundation
@testable import VideoAgentCore

/// The free voice's script handling: pieces of whole sentences, and the script's words timed by what the transcriber
/// heard.
@Suite struct SpeechScriptTests {
  private func words(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map(String.init) }

  @Test func shortSentencesShareAPieceAndALineBreakEndsOne() {
    let p = SpeechScript.pieces("Hi there. How are you?\nThis is line two. It has two sentences.")
    #expect(p.map(\.text) == ["Hi there. How are you?", "This is line two. It has two sentences."])
    #expect(p.map(\.lineEnd) == [true, false], "a line break follows the first; nothing follows the last")
  }

  @Test func piecesStayUnderTheLimitAndKeepEveryWord() {
    let sentence = "This sentence is about sixty characters long, more or less."
    let script = Array(repeating: sentence, count: 10).joined(separator: " ")
    let p = SpeechScript.pieces(script, most: 130)
    #expect(p.count == 5)
    #expect(p.allSatisfy { $0.text.count <= 130 })
    #expect(p.flatMap { words($0.text) } == words(script), "pieces split only at spaces")
  }

  @Test func aLongSentenceIsSplitAtACommaThenAtSpaces() {
    let long = (1...30).map { "word\($0)" }.joined(separator: " ") + ", " + (31...60).map { "word\($0)" }.joined(separator: " ") + "."
    let p = SpeechScript.pieces(long, most: 120)
    #expect(p.count >= 2)
    #expect(p.allSatisfy { $0.text.count <= 120 })
    #expect(p.flatMap { words($0.text) } == words(long))
  }

  @Test func blankLinesAndSpacesAreDropped() {
    #expect(SpeechScript.pieces("  \n\n  Hello.  \n ").map(\.text) == ["Hello."])
    #expect(SpeechScript.pieces("   ").isEmpty)
  }

  @Test func heardWordsGiveTheScriptsWordsTheirTimes() {
    let script = "Open on your face, not your logo."
    let heard = [Word(w: "Open", a: 0.1, b: 0.4), Word(w: "on", a: 0.4, b: 0.5), Word(w: "your", a: 0.5, b: 0.7),
                 Word(w: "face,", a: 0.7, b: 1.1), Word(w: "not", a: 1.3, b: 1.5), Word(w: "your", a: 1.5, b: 1.7),
                 Word(w: "logo.", a: 1.7, b: 2.2)]
    let t = SpeechScript.timedWords(script, heard: heard, spoken: [.init(text: script, a: 0, b: 2.4)])
    #expect(t.map(\.w) == words(script), "the script's spelling and punctuation, as the captions show it")
    #expect(t.map(\.a) == heard.map(\.a))
    #expect(t.map(\.b) == heard.map(\.b))
  }

  @Test func aWordHeardDifferentlyFitsBetweenItsNeighbours() {
    let script = "The first two seconds decide everything."
    // heard "2" for "two": that word gets a time between "first" and "seconds"
    let heard = [Word(w: "The", a: 0, b: 0.2), Word(w: "first", a: 0.2, b: 0.6), Word(w: "2", a: 0.6, b: 0.9),
                 Word(w: "seconds", a: 0.9, b: 1.4), Word(w: "decide", a: 1.4, b: 1.8), Word(w: "everything.", a: 1.8, b: 2.5)]
    let t = SpeechScript.timedWords(script, heard: heard, spoken: [.init(text: script, a: 0, b: 2.6)])
    #expect(t[2].w == "two")
    #expect(t[2].a >= 0.6 - 1e-9 && t[2].b <= 0.9 + 1e-9, "\(t[2])")
    #expect(t[3].a == 0.9)
    #expect(zip(t, t.dropFirst()).allSatisfy { $0.b <= $1.a + 1e-9 }, "in order")
  }

  @Test func withNothingHeardEachPiecesWordsShareItsTime() {
    let spoken: [SpeechScript.Spoken] = [.init(text: "One two.", a: 0, b: 1), .init(text: "Three four five.", a: 1.5, b: 3)]
    let t = SpeechScript.timedWords("One two.\nThree four five.", heard: [], spoken: spoken)
    #expect(t.map(\.w) == ["One", "two.", "Three", "four", "five."])
    #expect(t[0].a == 0 && t[1].b == 1)
    #expect(t[2].a == 1.5 && t[4].b == 3, "the second piece's words start at its own time, after the pause")
  }

  @Test func wordsBeforeTheFirstAndAfterTheLastHeardWordStayInTheSound() {
    let script = "Well, hello there friend."
    let heard = [Word(w: "hello", a: 0.5, b: 0.8), Word(w: "there", a: 0.8, b: 1.0)]
    let t = SpeechScript.timedWords(script, heard: heard, spoken: [.init(text: script, a: 0, b: 1.6)])
    #expect(t[0].a >= 0 && t[0].b <= 0.5 + 1e-9, "\(t[0])")
    #expect(t[3].a >= 1.0 - 1e-9 && t[3].b <= 1.6 + 1e-9, "\(t[3])")
  }

  @Test func aWordTheTranscriberAddedTakesNoScriptWordsTime() {
    let script = "It’s your story. Tell it."
    // heard a curly-quote word in lower case, and an extra "um" the voice never said: the script's words still line up
    let heard = [Word(w: "it's", a: 0.1, b: 0.3), Word(w: "your", a: 0.3, b: 0.5), Word(w: "um", a: 0.5, b: 0.6),
                 Word(w: "Story", a: 0.6, b: 1.0), Word(w: "tell", a: 1.3, b: 1.5), Word(w: "it", a: 1.5, b: 1.7)]
    let t = SpeechScript.timedWords(script, heard: heard, spoken: [.init(text: "It’s your story.", a: 0, b: 1.1), .init(text: "Tell it.", a: 1.3, b: 1.8)])
    #expect(t.map(\.w) == ["It’s", "your", "story.", "Tell", "it."], "the script's own spelling")
    #expect(t.map(\.a) == [0.1, 0.3, 0.6, 1.3, 1.5], "\(t)")
    #expect(t.map(\.b) == [0.3, 0.5, 1.0, 1.5, 1.7], "\(t)")
  }

  @Test func timesRunForwardsWhenAWordWasntHeard() {
    let script = "One two three four five six."
    // the transcriber missed "four": it fits between "three" and "five", and the captions run forwards
    let heard = [Word(w: "one", a: 0, b: 0.2), Word(w: "two", a: 0.2, b: 0.4), Word(w: "three", a: 0.4, b: 0.6),
                 Word(w: "five", a: 0.9, b: 1.1), Word(w: "six", a: 1.1, b: 1.3)]
    let t = SpeechScript.timedWords(script, heard: heard, spoken: [.init(text: script, a: 0, b: 1.4)])
    #expect(t.count == 6)
    #expect(zip(t, t.dropFirst()).allSatisfy { $0.a <= $1.a + 1e-9 && $0.b <= $1.b + 1e-9 }, "\(t)")
    #expect(t[3].a >= 0.6 - 1e-9 && t[3].b <= 0.9 + 1e-9, "four, unheard, fits in the gap: \(t[3])")
    #expect(t.allSatisfy { $0.b >= $0.a }, "no word ends before it starts")
  }
}
