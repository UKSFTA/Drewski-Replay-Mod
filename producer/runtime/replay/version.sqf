// Replay runtime revision. Bump this value by hand whenever anything under
// producer/runtime/replay changes: a playback fix, an added, removed or
// renamed file, or a changed constant. Keep it deterministic. Do not derive it
// from git or a build timestamp: the release build runs from an export with no
// .git, so the value must travel with these sources.
BRP_runtimeRevision = "20261212.14";
