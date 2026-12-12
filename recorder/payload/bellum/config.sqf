// In-game playback uses the installed world. Opt in only for legacy browser exports.
BAR_recordFlight = missionNamespace getVariable ["BAR_recordFlight",true];
BAR_browserExport = missionNamespace getVariable ["BAR_browserExport", false];
// Override in init.sqf BEFORE starting bellum/init.sqf. No client addon required.
BAR_interval = missionNamespace getVariable ["BAR_interval", 0.5];
// Browser snapshots keep their existing rate. Rich owner-local transforms target 10 Hz.
BAR_recordReplayState = missionNamespace getVariable ["BAR_recordReplayState", true];
BAR_recordBrowserSnapshots = BAR_browserExport || {!BAR_recordReplayState};
BAR_replayInterval = (missionNamespace getVariable ["BAR_replayInterval", 0.1]) max 0.05 min 1;
BAR_replayEquipmentInterval = (missionNamespace getVariable ["BAR_replayEquipmentInterval", 2]) max 0.5;
BAR_replayQueueLimit = (missionNamespace getVariable ["BAR_replayQueueLimit", 32768]) max 128 min 65536;
BAR_replayRateLimit = (missionNamespace getVariable ["BAR_replayRateLimit", 20000]) max 100 min 40000;
BAR_vehicleAnimationLimit = (missionNamespace getVariable ["BAR_vehicleAnimationLimit",32]) max 0 min 96;
BAR_heartbeat = missionNamespace getVariable ["BAR_heartbeat", 5];
BAR_budgetMS = missionNamespace getVariable ["BAR_budgetMS", 1];
BAR_queueLimit = missionNamespace getVariable ["BAR_queueLimit", 16000];
// Longest packet the RPT path accepts, counted on the unescaped packet text. The engine
// truncates the escaped line, so this stays below that limit with the quote allowance spare.
BAR_lineCap = (missionNamespace getVariable ["BAR_lineCap", 900]) max 200 min 100000;
// Longest a row waits in the queue for a dense line, in milliseconds. This is
// transport latency, not a recovery window: the round's first row always bounds it.
BAR_batchAge = (missionNamespace getVariable ["BAR_batchAge", 200]) max 0 min 2000;
BAR_terrainRes = missionNamespace getVariable ["BAR_terrainRes", 513];
BAR_recordTerrain = BAR_browserExport && {missionNamespace getVariable ["BAR_recordTerrain",true]};
// Optional full SHA-256 map id from the viewer export. Keep empty for normal surveys.
BAR_mapReference = missionNamespace getVariable ["BAR_mapReference", ""];
BAR_recordScenery = BAR_browserExport && {missionNamespace getVariable ["BAR_recordScenery",true]};
BAR_recordWater = BAR_browserExport && {missionNamespace getVariable ["BAR_recordWater",true]};
// Stay aggressive until both surveys finish. Disable to use the timed window below.
BAR_surveyFullThrottle = missionNamespace getVariable ["BAR_surveyFullThrottle", true];
// With full throttle disabled, zero restores background-only surveying.
BAR_surveyFastSeconds = (missionNamespace getVariable ["BAR_surveyFastSeconds", 60]) max 0 min 120;
BAR_sceneryTile = (missionNamespace getVariable ["BAR_sceneryTile", 250]) max 100 min 500;
// Full survey bypasses tree quotas. Set false to restore the bounded sample.
BAR_allTrees = missionNamespace getVariable ["BAR_allTrees", true];
BAR_treeLimit = (missionNamespace getVariable ["BAR_treeLimit", 150000]) max 0 min 300000;
BAR_buildingLimit = (missionNamespace getVariable ["BAR_buildingLimit", 20000]) max 0 min 50000;
BAR_recordShots = missionNamespace getVariable ["BAR_recordShots", true];
BAR_traceProjectiles = missionNamespace getVariable ["BAR_traceProjectiles", true];
BAR_traceLimit = (missionNamespace getVariable ["BAR_traceLimit", 128]) max 1 min 512;
BAR_grenadeLimit = (missionNamespace getVariable ["BAR_grenadeLimit", 64]) max 1 min 128;
// Zero means follow until the engine removes the projectile; no time cutoff.
BAR_traceSeconds = missionNamespace getVariable ["BAR_traceSeconds", 0];
BAR_traceInterval = (missionNamespace getVariable ["BAR_traceInterval", 0.05]) max 0.05;
// Round-robin sampling spreads this per-machine allowance across active tracks.
BAR_traceSamplesPerTick = (missionNamespace getVariable ["BAR_traceSamplesPerTick", 32]) max 1 min 64;
// Error bounds apply to observed samples, not unobserved engine flight.
BAR_adaptiveTraces = missionNamespace getVariable ["BAR_adaptiveTraces", true];
BAR_traceError = (missionNamespace getVariable ["BAR_traceError", 0.25]) max 0.1 min 5;
BAR_grenadeError = (missionNamespace getVariable ["BAR_grenadeError", 0.1]) max 0.1 min 2;
BAR_traceMaxGap = (missionNamespace getVariable ["BAR_traceMaxGap", 0.25]) max 0.05 min 0.4;

BAR_recordRoads = BAR_browserExport && {missionNamespace getVariable ["BAR_recordRoads",true]};
BAR_extraSceneryLimit = (missionNamespace getVariable ["BAR_extraSceneryLimit",250000]) max 0 min 1000000;

// Brief, non-modal startup receipt. Set 0 before init to disable.
BAR_statusSeconds=(missionNamespace getVariable ["BAR_statusSeconds",15]) max 0 min 30;
