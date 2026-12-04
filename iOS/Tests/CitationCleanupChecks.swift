@main
struct CitationCleanupChecks {
    static func main() {
        let cases: [(input: String, skip: Bool, expected: String)] = [
            ("A result [@campagnolaLocalConnectivitySynaptic2022].", true, "A result."),
            ("A result [@rajanEigenvalueSpectraRandom2006; @mastrogiuseppeLinkingConnectivityDynamics2018; @harrisEffectSparsityNetwork2023].", true, "A result."),
            ("A result [@cite, p. 4] and another.", true, "A result and another."),
            ("A result [@cite].", false, "A result [@cite]."),
            ("[ordinary brackets] and @aMention", true, "[ordinary brackets] and @aMention"),
            ("[@link](https://example.com)", true, "[@link](https://example.com)"),
            ("  [@citationOnly]  ", true, ""),
            ("A paragraph.\n\n Next [@cite].", true, "A paragraph.\n\n Next.")
        ]
        for (input, skip, expected) in cases {
            precondition(CitationCleanup.prepare(input, skippingCitations: skip) == expected, "Unexpected cleanup for: \(input)")
        }
        print("Passed \(cases.count) citation cleanup checks")
    }
}
