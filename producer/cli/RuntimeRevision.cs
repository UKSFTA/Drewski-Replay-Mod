using System;
using System.Text.RegularExpressions;

namespace Bellum.Cli {
    // A replay carries its own copy of the runtime, so a playback fix never
    // reaches a replay that already exists. The revision names that copy. The
    // parse and the wording live here, away from the host tools, so the test
    // project links this file alone.
    internal static class RuntimeRevision {
        static readonly Regex Constant=new Regex("BRP_runtimeRevision\\s*=\\s*\"([^\"\\s]*)\"",RegexOptions.Compiled);

        // The first revision constant in a runtime source file, or empty.
        public static string Read(string text) {
            if (text==null) return String.Empty;
            Match match=Constant.Match(text);
            return match.Success ? match.Groups[1].Value : String.Empty;
        }

        // One line when the replay differs from this toolkit, else null. An
        // unknown shipped revision stays quiet, because the tool cannot tell.
        public static string Warning(string shipped,string embedded) {
            if (String.IsNullOrEmpty(shipped) || String.Equals(shipped,embedded,StringComparison.Ordinal)) return null;
            if (String.IsNullOrEmpty(embedded))
                return "This replay carries no runtime revision. This toolkit ships "+shipped+". Reconvert the log to play the current runtime.";
            return "Replay runtime "+embedded+" differs from this toolkit's "+shipped+". Reconvert the log to play the current runtime.";
        }
    }
}
