import DesignKit
import Testing

struct LineBreaksTests {
    @Test func breaksAfterEachDotInsideAHost() {
        #expect("staging.coder.example.com".breakingAfterDots == "staging.\u{200B}coder.\u{200B}example.\u{200B}com")
    }

    @Test func leavesADotAtTheEndOrBeforeASpace() {
        #expect("coder.example.com.".breakingAfterDots == "coder.\u{200B}example.\u{200B}com.")
        #expect("Can't reach coder.example.com. The request timed out.".breakingAfterDots
            == "Can't reach coder.\u{200B}example.\u{200B}com. The request timed out.")
    }

    @Test func changesNothingWithoutDots() {
        #expect("".breakingAfterDots == "")
        #expect("localhost".breakingAfterDots == "localhost")
    }

    @Test func breaksAfterPathSeparatorsInsideACommand() {
        #expect("PATH=\"$HOME/tools/bin:$PATH\"".breakingAfterPathSeparators
            == "PATH=\u{200B}\"$HOME/\u{200B}tools/\u{200B}bin:\u{200B}$PATH\"")
    }

    @Test func keepsDoubleSlashesAndTrailingSeparatorsWhole() {
        #expect("https://coder.example.com/api/".breakingAfterPathSeparators
            == "https://\u{200B}coder.example.com/\u{200B}api/")
        #expect("cd / && ls".breakingAfterPathSeparators == "cd / && ls")
    }

    @Test func breaksAURLAfterItsDotsAndSlashes() {
        #expect("https://coder.example.com/login".breakingInURL
            == "https://\u{200B}coder.\u{200B}example.\u{200B}com/\u{200B}login")
    }

    @Test func breaksATerraformAddressAfterItsDotsAndUnderscores() {
        #expect("module.code_server.coder_app.main".breakingInIdentifier
            == "module.\u{200B}code_\u{200B}server.\u{200B}coder_\u{200B}app.\u{200B}main")
        #expect("_private.".breakingInIdentifier == "_\u{200B}private.")
    }

    @Test func breaksAnAddressBeforeItsPortAndAfterItsHostDots() {
        #expect("listening on http://127.0.0.1:13337/".breakingInAddresses
            == "listening on http://127.0.0.1:\u{200B}13337/")
        #expect("registry.npmjs.org port 443".breakingInAddresses == "registry.\u{200B}npmjs.\u{200B}org port 443")
        #expect("error: done in 18.6s at v4.96.4".breakingInAddresses == "error: done in 18.6s at v4.96.4")
    }
}
