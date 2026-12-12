using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace Bellum.Cli.Tests {
    // Game locator cases. Run by `dotnet test producer/cli/tests`, which builds
    // this program and executes it through the folder's Directory.Build.targets.
    internal static class Program {
        static int cases;
        static int failures;

        static int Main() {
            string area=Path.Combine(Path.GetTempPath(),"DrewskiLocatorTests-"+Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(area);
            try {
                Case("vdf reads every library path",delegate { VdfPaths(area); });
                Case("vdf unescapes a Windows path",delegate { VdfEscaped(area); });
                Case("vdf without path keys yields nothing",delegate { VdfWithoutPaths(area); });
                Case("probe accepts Addons with anims_f_data.pbo",delegate { ProbeExact(area); });
                Case("probe accepts a lowercase addons folder",delegate { ProbeLowercase(area); });
                Case("probe rejects a folder without anims_f_data.pbo",delegate { ProbeMissingFile(area); });
                Case("probe rejects a missing folder",delegate { ProbeMissingDirectory(area); });
                Case("candidates keep the documented order",delegate { CandidatesOrder(area); });
                Case("explicit game route wins",delegate { FindExplicit(area); });
                Case("ARMA3_PATH route resolves",delegate { FindEnvironment(area); });
                Case("a server install beside the tool resolves",delegate { FindBesideTool(area); });
                Case("a Steam library resolves through libraryfolders.vdf",delegate { FindSteamLibrary(area); });
                Case("no install reports the probe and the routes",delegate { FindNothing(area); });
                Case("missions find a Proton prefix folder",delegate { MissionsProton(area); });
                Case("missions find a second Proton user",delegate { MissionsUser(area); });
                Case("missions override resolves and reports a miss",delegate { MissionsOverride(area); });
                Case("no missions folder names both candidates",delegate { MissionsMissing(area); });
                Case("selection takes the newest finished log",delegate { SelectionNewest(area); });
                Case("selection accepts a .log file",delegate { SelectionLog(area); });
                Case("selection names the newest three candidates",delegate { SelectionMissing(area); });
                Case("selection ignores a compressed or packed newest file",delegate { SelectionIgnored(area); });
                Case("installdir comes from the app manifest",delegate { InstallDirManifest(area); });
                Case("installdir keeps a quoted name with spaces",delegate { InstallDirSpaces(area); });
                Case("a missing manifest keeps the shipped folder name",delegate { InstallDirMissing(area); });
                Case("a malformed manifest falls back without throwing",delegate { InstallDirMalformed(area); });
                Case("a library with a recorded install folder resolves",delegate { FindRenamedInstall(area); });
                Case("a two-library list finds the game in the second",delegate { FindSecondLibrary(area); });
                Case("an escaped library path is unescaped before the search",delegate { FindEscapedLibrary(area); });
                Case("a root without a library list is still probed",delegate { FindMissingList(area); });
                Case("a malformed library list is ignored",delegate { FindMalformedList(area); });
                Case("a server install answers an archive-only search",delegate { FindServerInstall(area); });
                Case("a miss names the roots and the absent list",delegate { FindMissMessage(area); });
                Case("flatpak and snap roots appear only when they exist",delegate { SteamRootsPlatform(area); });
                Case("a truncated log ends at its last heartbeat",delegate { TruncationEndsAtHeartbeat(area); });
                Case("a log cut before any heartbeat keeps the fallback",delegate { TruncationWithoutHeartbeat(area); });
                Case("a complete log carries no truncation",delegate { TruncationComplete(area); });
                Case("selection takes a truncated log with a heartbeat",delegate { SelectionTruncated(area); });
                Case("selection names a stale heartbeat instead of denying it",delegate { SelectionStaleHeartbeat(area); });
                Case("a matching runtime revision prints no warning",delegate { RevisionMatch(area); });
                Case("a different runtime revision names both values",delegate { RevisionDiffers(area); });
                Case("an absent runtime revision names the toolkit",delegate { RevisionAbsent(area); });
            } finally {
                string full=Path.GetFullPath(area);
                string parent=Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
                if (String.Equals(Path.GetDirectoryName(full),parent,StringComparison.Ordinal) &&
                    System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(full),"^DrewskiLocatorTests-[a-f0-9]{32}$"))
                    Directory.Delete(full,true);
            }
            Console.WriteLine("cases "+cases.ToString());
            if (failures>0) { Console.WriteLine("FAILED: "+failures.ToString()+" of "+cases.ToString()+" cases"); return 1; }
            Console.WriteLine("PASS: "+cases.ToString()+" locator cases.");
            return 0;
        }

        static void Case(string name,Action body) {
            cases++;
            try { body(); }
            catch (Exception error) { failures++; Console.WriteLine("FAIL "+name+": "+error.Message); }
        }

        static void Check(bool condition,string message) {
            if (!condition) throw new InvalidOperationException(message);
        }

        static void VdfPaths(string area) {
            List<string> libraries=GameLocator.Libraries("\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"/ext/SteamLibrary\"\n\t}\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\"/data/Steam\"\n\t}\n}");
            Check(libraries.Count==2,"expected two libraries, got "+libraries.Count.ToString());
            Check(libraries[0]=="/ext/SteamLibrary","first path "+libraries[0]);
            Check(libraries[1]=="/data/Steam","second path "+libraries[1]);
        }

        static void VdfEscaped(string area) {
            List<string> libraries=GameLocator.Libraries("\"path\"\t\t\"D:\\\\Games\\\\Steam\"");
            Check(libraries.Count==1,"expected one library, got "+libraries.Count.ToString());
            Check(libraries[0]=="D:\\Games\\Steam","unescaped path "+libraries[0]);
        }

        static void VdfWithoutPaths(string area) {
            Check(GameLocator.Libraries("\"libraryfolders\" { \"contentstatsid\" \"42\" }").Count==0,"unexpected library");
            Check(GameLocator.Libraries(null).Count==0,"null manifest");
            Check(GameLocator.Libraries(String.Empty).Count==0,"empty manifest");
        }

        static void ProbeExact(string area) {
            string game=MakeGame(area,"Exact","Addons",true);
            Check(GameLocator.Validate(game)==Path.GetFullPath(game),"exact probe rejected");
        }

        static void ProbeLowercase(string area) {
            string game=MakeGame(area,"Lower","addons",true);
            Check(GameLocator.Validate(game)==Path.GetFullPath(game),"lowercase addons rejected");
        }

        static void ProbeMissingFile(string area) {
            string game=MakeGame(area,"Missing","Addons",false);
            Check(GameLocator.Validate(game)==null,"accepted a folder without the probe");
        }

        static void ProbeMissingDirectory(string area) {
            Check(GameLocator.Validate(Path.Combine(area,"absent"))==null,"accepted a missing folder");
            Check(GameLocator.Validate(String.Empty)==null,"accepted an empty path");
        }

        static void CandidatesOrder(string area) {
            string previous=Environment.GetEnvironmentVariable("ARMA3_PATH");
            try {
                Environment.SetEnvironmentVariable("ARMA3_PATH",Path.Combine(area,"from-env"));
                string tool=Path.Combine(area,"cli","bin");
                List<string> candidates=GameLocator.Candidates(Path.Combine(area,"explicit"),tool,new string[0]);
                Check(candidates[0]==Path.Combine(area,"explicit"),"explicit is not first: "+candidates[0]);
                Check(candidates.Contains(Path.Combine(area,"from-env")),"ARMA3_PATH missing");
                Check(candidates.Contains(tool),"tool folder missing");
                Check(candidates.Contains(Path.Combine(area,"cli")),"parent of the tool folder missing");
                Check(candidates.IndexOf(Path.Combine(area,"explicit"))<candidates.IndexOf(Path.Combine(area,"from-env")),"explicit must precede the environment");
            } finally {
                Environment.SetEnvironmentVariable("ARMA3_PATH",previous);
            }
        }

        static void FindExplicit(string area) {
            string game=MakeGame(area,"Explicit","Addons",true);
            MakeGame(area,"Ignored","Addons",true);
            Check(GameLocator.Find(game,Path.Combine(area,"bin"),new string[0])==Path.GetFullPath(game),"explicit route lost");
        }

        static void FindEnvironment(string area) {
            string game=MakeGame(area,"FromEnv","Addons",true);
            string previous=Environment.GetEnvironmentVariable("ARMA3_PATH");
            try {
                Environment.SetEnvironmentVariable("ARMA3_PATH",game);
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[0])==Path.GetFullPath(game),"environment route lost");
            } finally {
                Environment.SetEnvironmentVariable("ARMA3_PATH",previous);
            }
        }

        static void FindBesideTool(string area) {
            string server=MakeGame(area,"server","addons",true);
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,server,new string[0])==Path.GetFullPath(server),"beside-tool route lost");
            });
        }

        static void FindSteamLibrary(string area) {
            string library=Path.Combine(area,"library");
            string game=MakeGame(Path.Combine(library,"steamapps","common"),"Arma 3","Addons",true);
            string root=Path.Combine(area,"steam-root");
            Directory.CreateDirectory(Path.Combine(root,"steamapps"));
            File.WriteAllText(Path.Combine(root,"steamapps","libraryfolders.vdf"),
                "\"libraryfolders\"\n{\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\""+library.Replace("\\","\\\\")+"\"\n\t}\n}");
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{root})==Path.GetFullPath(game),"steam route lost");
            });
        }

        static void FindSecondLibrary(string area) {
            string first=Path.Combine(area,"second-first");
            Directory.CreateDirectory(Path.Combine(first,"steamapps"));
            string second=Path.Combine(area,"second-second");
            string game=MakeGame(Path.Combine(second,"steamapps","common"),"Arma 3","Addons",true);
            string root=ListRoot(area,"second-root",Vdf(first,second));
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{root})==Path.GetFullPath(game),"the second library was not searched");
            });
        }

        // A doubled backslash is the only escape Steam writes, so it must reach
        // the search as one separator.
        static void FindEscapedLibrary(string area) {
            string library=Path.Combine(area,"esc\\lib");
            string game=MakeGame(Path.Combine(library,"steamapps","common"),"Arma 3","Addons",true);
            string root=ListRoot(area,"escaped-root",Vdf(library));
            Check(GameLocator.Libraries(Vdf(library))[0]==library,"the escape was not undone");
            Check(GameLocator.Candidates(null,Path.Combine(area,"bin"),new string[]{root}).Contains(game),"the escaped library is not a candidate: "+game);
            if (OperatingSystem.IsWindows()) return; // A Windows folder name cannot hold a backslash.
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{root})==Path.GetFullPath(game),"an escaped library path was not searched");
            });
        }

        static void FindMissingList(string area) {
            string library=Path.Combine(area,"no-list");
            string game=MakeGame(Path.Combine(library,"steamapps","common"),"Arma 3","Addons",true);
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{library})==Path.GetFullPath(game),"a root without a library list was not probed");
            });
        }

        static void FindMalformedList(string area) {
            string truncated="\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"";
            string root=ListRoot(area,"malformed-root",truncated);
            Check(GameLocator.Libraries(truncated).Count==0,"a truncated list yielded a path");
            string body=Path.Combine(area,"malformed-body");
            string game=MakeGame(Path.Combine(body,"steamapps","common"),"Arma 3","Addons",true);
            File.WriteAllText(Path.Combine(body,"steamapps","libraryfolders.vdf"),"not a library list");
            Check(GameLocator.Libraries("not a library list").Count==0,"garbage yielded a path");
            WithoutEnvironment(delegate {
                try {
                    GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{root});
                    throw new InvalidOperationException("a truncated list was accepted as a game route");
                } catch (CliException error) {
                    Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                    Check(error.Message.IndexOf("Read ",StringComparison.Ordinal)>=0,"a readable list was not named: "+error.Message);
                }
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{body})==Path.GetFullPath(game),"a garbage list stopped the root probe");
            });
        }

        static void FindServerInstall(string area) {
            string library=Path.Combine(area,"server-library");
            string server=MakeGame(Path.Combine(library,"steamapps","common"),GameLocator.ServerFolder,"Addons",true);
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{library},true)==Path.GetFullPath(server),"the server package was not accepted for the archive");
                try {
                    GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{library},false);
                    throw new InvalidOperationException("a server package answered a client search");
                } catch (CliException error) {
                    Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                }
            });
        }

        static void FindMissMessage(string area) {
            string library=Path.Combine(area,"miss-library");
            Directory.CreateDirectory(Path.Combine(library,"steamapps"));
            WithoutEnvironment(delegate {
                try {
                    GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{library});
                    throw new InvalidOperationException("found a game that is not installed");
                } catch (CliException error) {
                    Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                    Check(error.Message.IndexOf(library,StringComparison.Ordinal)>=0,"the root is not named: "+error.Message);
                    Check(error.Message.IndexOf("Steam libraries: ",StringComparison.Ordinal)>=0,"the discovered library is not named: "+error.Message);
                    Check(error.Message.IndexOf("No libraryfolders.vdf was readable",StringComparison.Ordinal)>=0,"the absent list is not named: "+error.Message);
                    Check(error.Message.IndexOf('\n')<0,"the failure is more than one line: "+error.Message);
                }
            });
        }

        // A library list in Steam's own shape: numbered blocks, each with a path.
        static string Vdf(params string[] libraries) {
            var text=new StringBuilder("\"libraryfolders\"\n{\n");
            for (int i=0;i<libraries.Length;i++)
                text.Append("\t\"").Append(i.ToString(CultureInfo.InvariantCulture)).Append("\"\n\t{\n\t\t\"path\"\t\t\"")
                    .Append(libraries[i].Replace("\\","\\\\")).Append("\"\n\t}\n");
            text.Append("}\n");
            return text.ToString();
        }

        static string ListRoot(string area,string name,string list) {
            string root=Path.Combine(area,name);
            Directory.CreateDirectory(Path.Combine(root,"steamapps"));
            File.WriteAllText(Path.Combine(root,"steamapps","libraryfolders.vdf"),list);
            return root;
        }

        static void FindNothing(string area) {
            WithoutEnvironment(delegate {
                try {
                    GameLocator.Find(null,Path.Combine(area,"bin"),new string[0]);
                    throw new InvalidOperationException("found a game that is not installed");
                } catch (CliException error) {
                    Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                    Check(error.Message.IndexOf("Addons/anims_f_data.pbo",StringComparison.Ordinal)>=0,"probe not named: "+error.Message);
                }
            });
        }

        static void MissionsProton(string area) {
            string library="library";
            string expected=Path.Combine(area,library,"steamapps","compatdata","107410","pfx","drive_c","users","steamuser","Documents","Arma 3","missions");
            Directory.CreateDirectory(expected);
            string shared=Path.Combine(area,library);
            string candidate=Path.Combine(shared,Missions.ProtonRelative.Replace('/',Path.DirectorySeparatorChar));
            string resolved=Missions.Resolve(candidate);
            Check(resolved!=null && Same(resolved,expected),"lower-case missions folder not resolved: "+resolved);
            Check(Missions.Candidates(new string[]{shared}).Contains(candidate),"the Proton candidate is missing");
        }

        static void MissionsUser(string area) {
            string shared=Path.Combine(area,"library-users");
            string expected=Path.Combine(shared,"steamapps","compatdata","107410","pfx","drive_c","users","player","Documents","Arma 3","Missions");
            Directory.CreateDirectory(expected);
            foreach (string candidate in Missions.Candidates(new string[]{shared})) {
                string resolved=Missions.Resolve(candidate);
                if (resolved!=null && Same(resolved,expected)) return;
            }
            throw new InvalidOperationException("a second Proton user was not found");
        }

        static void MissionsOverride(string area) {
            string chosen=Path.Combine(area,"chosen");
            Directory.CreateDirectory(chosen);
            Check(Same(Missions.Find(chosen,new string[0]),Path.GetFullPath(chosen)),"the override was lost");
            string absent=Path.Combine(area,"absent");
            try {
                Missions.Find(absent,new string[0]);
                throw new InvalidOperationException("accepted a missing override");
            } catch (CliException error) {
                Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                Check(error.Message.IndexOf(absent,StringComparison.Ordinal)>=0,"the missing path is not named: "+error.Message);
            }
        }

        static void MissionsMissing(string area) {
            try {
                string found=Missions.Find(null,new string[]{Path.Combine(area,"no-steam")});
                // A host that already has a missions folder legitimately finds it.
                Check(Directory.Exists(found),"returned a folder that does not exist: "+found);
            } catch (CliException error) {
                Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                Check(error.Message.IndexOf("--missions",StringComparison.Ordinal)>=0,"the override flag is not named: "+error.Message);
                Check(error.Message.IndexOf("Documents",StringComparison.Ordinal)>=0,"the Windows candidate is not named: "+error.Message);
                Check(error.Message.IndexOf("compatdata",StringComparison.Ordinal)>=0,"the Proton candidate is not named: "+error.Message);
            }
        }

        static void SelectionNewest(string area) {
            string logs=Path.Combine(area,"logs");
            Directory.CreateDirectory(logs);
            Write(logs,"finished.rpt",Rows(true,true));
            Write(logs,"unfinished.log",Rows(false,true));
            Age(logs,"finished.rpt",TimeSpan.FromMinutes(10));
            Check(Same(Selection.Resolve(logs),Path.Combine(logs,"finished.rpt")),"the newest finished log was not chosen");
            Check(Same(Selection.Resolve(Path.Combine(logs,"unfinished.log")),Path.Combine(logs,"unfinished.log")),"a direct file was rejected");
        }

        static void SelectionLog(string area) {
            string logs=Path.Combine(area,"log-folder");
            Directory.CreateDirectory(logs);
            Write(logs,"capture.log",Rows(true,true));
            Check(Same(Selection.Resolve(logs),Path.Combine(logs,"capture.log")),"a .log capture was not chosen");
        }

        static void SelectionMissing(string area) {
            string logs=Path.Combine(area,"unfinished");
            Directory.CreateDirectory(logs);
            Write(logs,"a.log",Rows(false,false));
            Write(logs,"b.rpt",Rows(true,false));
            Write(logs,"c.txt",Rows(false,true));
            Write(logs,"d.log",Rows(false,false));
            Age(logs,"a.log",TimeSpan.FromMinutes(1));
            Age(logs,"b.rpt",TimeSpan.FromMinutes(2));
            Age(logs,"c.txt",TimeSpan.FromMinutes(3));
            Age(logs,"d.log",TimeSpan.FromMinutes(4));
            try {
                Selection.Resolve(logs);
                throw new InvalidOperationException("chose an unfinished log");
            } catch (CliException error) {
                Check(error.Code==CliException.NotFound,"wrong exit code "+error.Code.ToString());
                Check(error.Message.IndexOf('\n')<0,"the failure is more than one line: "+error.Message);
                Check(error.Message.IndexOf("a.log",StringComparison.Ordinal)>=0 && error.Message.IndexOf("b.rpt",StringComparison.Ordinal)>=0 && error.Message.IndexOf("c.txt",StringComparison.Ordinal)>=0,"the newest three are not named: "+error.Message);
                Check(error.Message.IndexOf("d.log",StringComparison.Ordinal)<0,"a fourth candidate was named: "+error.Message);
                Check(error.Message.IndexOf("no end row",StringComparison.Ordinal)>=0,"the missing marker is not named: "+error.Message);
            }
        }

        static void SelectionIgnored(string area) {
            string logs=Path.Combine(area,"packed");
            Directory.CreateDirectory(logs);
            Write(logs,"older.rpt",Rows(true,true));
            File.WriteAllBytes(Path.Combine(logs,"newest.aar.gz"),new byte[]{31,139,8,0});
            Age(logs,"older.rpt",TimeSpan.FromMinutes(5));
            Check(Same(Selection.Resolve(logs),Path.Combine(logs,"older.rpt")),"a packed file was chosen");
        }

        // The runtime stamp is read from its constant, and the warning wording
        // is fixed so the tool never reports a stale replay in two ways.
        static void RevisionMatch(string area) {
            Check(RuntimeRevision.Read("BRP_runtimeRevision = \"20261212.1\";")=="20261212.1","the constant was not read");
            Check(RuntimeRevision.Read("// no constant here\n")==String.Empty,"an absent constant was not empty");
            Check(RuntimeRevision.Warning("20261212.1","20261212.1")==null,
                "a matching revision warned: "+RuntimeRevision.Warning("20261212.1","20261212.1"));
        }

        static void RevisionDiffers(string area) {
            string warning=RuntimeRevision.Warning("20261212.1","20261211.3");
            Check(warning=="Replay runtime 20261211.3 differs from this toolkit's 20261212.1. Reconvert the log to play the current runtime.",
                "a different revision printed: "+warning);
            Check(warning.IndexOf('\n')<0,"the warning is more than one line");
        }

        static void RevisionAbsent(string area) {
            string warning=RuntimeRevision.Warning("20261212.1",String.Empty);
            Check(warning=="This replay carries no runtime revision. This toolkit ships 20261212.1. Reconvert the log to play the current runtime.",
                "an absent revision printed: "+warning);
            Check(RuntimeRevision.Warning(String.Empty,"20261211.3")==null,"an unknown shipped revision warned");
        }

        // A synthetic manifest: Steam's own record of the install folder.
        static string ManifestLibrary(string area,string name,string installdir) {
            string library=Path.Combine(area,name);
            Directory.CreateDirectory(Path.Combine(library,"steamapps"));
            if (installdir!=null)
                File.WriteAllText(Path.Combine(library,"steamapps",GameLocator.AppManifest),
                    "\"AppState\"\n{\n\t\"appid\"\t\t\"107410\"\n\t\"name\"\t\t\"Arma 3\"\n\t\"installdir\"\t\t\""+installdir+"\"\n}\n");
            return library;
        }

        static void InstallDirManifest(string area) {
            string library=ManifestLibrary(area,"manifest-named","Arma3-Renamed");
            Check(GameLocator.InstallDirectory(library)=="Arma3-Renamed","the manifest folder was not read: "+GameLocator.InstallDirectory(library));
            string game=MakeGame(Path.Combine(library,"steamapps","common"),"Arma3-Renamed","Addons",true);
            Check(GameLocator.Candidates(null,Path.Combine(area,"bin"),new string[]{library}).Contains(game),"the recorded folder is not a candidate: "+game);
        }

        static void InstallDirSpaces(string area) {
            string library=ManifestLibrary(area,"manifest-spaces","Arma 3 Test Build");
            Check(GameLocator.InstallDirectory(library)=="Arma 3 Test Build","a quoted name with spaces was not kept: "+GameLocator.InstallDirectory(library));
        }

        static void InstallDirMissing(string area) {
            Check(GameLocator.InstallDirectory(ManifestLibrary(area,"manifest-absent",null))=="Arma 3","a missing manifest did not fall back");
            Check(GameLocator.InstallDirectory(Path.Combine(area,"manifest-no-folder"))=="Arma 3","an absent library did not fall back");
            Check(GameLocator.InstallDirectory(String.Empty)=="Arma 3","an empty library did not fall back");
        }

        static void InstallDirMalformed(string area) {
            string truncated=ManifestLibrary(area,"manifest-truncated",null);
            File.WriteAllText(Path.Combine(truncated,"steamapps",GameLocator.AppManifest),"\"AppState\"\n{\n\t\"installdir\"\n");
            Check(GameLocator.InstallDirectory(truncated)=="Arma 3","a key without a value did not fall back");
            string empty=ManifestLibrary(area,"manifest-empty","");
            Check(GameLocator.InstallDirectory(empty)=="Arma 3","an empty value did not fall back");
            string junk=ManifestLibrary(area,"manifest-junk",null);
            File.WriteAllText(Path.Combine(junk,"steamapps",GameLocator.AppManifest),"not a manifest at all");
            Check(GameLocator.InstallDirectory(junk)=="Arma 3","a manifest without the key did not fall back");
        }

        // The manifest folder name must reach discovery, not only the parser.
        static void FindRenamedInstall(string area) {
            string library=ManifestLibrary(area,"renamed-library","Arma3Modded");
            string game=MakeGame(Path.Combine(library,"steamapps","common"),"Arma3Modded","Addons",true);
            MakeGame(Path.Combine(library,"steamapps","common"),"Arma 3","Addons",true);
            string root=Path.Combine(area,"renamed-root");
            Directory.CreateDirectory(Path.Combine(root,"steamapps"));
            File.WriteAllText(Path.Combine(root,"steamapps","libraryfolders.vdf"),
                "\"libraryfolders\"\n{\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\""+library.Replace("\\","\\\\")+"\"\n\t}\n}");
            WithoutEnvironment(delegate {
                Check(GameLocator.Find(null,Path.Combine(area,"bin"),new string[]{root})==Path.GetFullPath(game),"the recorded install folder was not found");
            });
        }

        static void SteamRootsPlatform(string area) {
            string home=Path.Combine(area,"fake-home");
            string native=Path.Combine(home,".steam","steam");
            string share=Path.Combine(home,".local","share","Steam");
            string flatpak=Path.Combine(home,".var","app","com.valvesoftware.Steam",".local","share","Steam");
            string snap=Path.Combine(home,"snap","steam","common",".local","share","Steam");
            Directory.CreateDirectory(home);
            List<string> absent=new List<string>(GameLocator.SteamRoots(home));
            Check(!absent.Contains(flatpak),"a Flatpak root that does not exist was returned");
            Check(!absent.Contains(snap),"a Snap root that does not exist was returned");
            Check(!absent.Contains(native) && !absent.Contains(share),"a native root that does not exist was returned");
            Directory.CreateDirectory(native);
            Directory.CreateDirectory(share);
            Directory.CreateDirectory(flatpak);
            Directory.CreateDirectory(snap);
            List<string> found=new List<string>(GameLocator.SteamRoots(home));
            Check(found.Contains(native),"the ~/.steam/steam root is missing: "+String.Join(", ",found.ToArray()));
            Check(found.Contains(share),"the ~/.local/share/Steam root is missing: "+String.Join(", ",found.ToArray()));
            Check(found.IndexOf(native)<found.IndexOf(share),"the native roots are out of order");
            if (!OperatingSystem.IsLinux()) return;
            Check(found.Contains(flatpak),"the Flatpak root is missing: "+String.Join(", ",found.ToArray()));
            Check(found.Contains(snap),"the Snap root is missing: "+String.Join(", ",found.ToArray()));
            Check(found.IndexOf(share)<found.IndexOf(flatpak),"Flatpak must follow the native roots");
            Check(found.IndexOf(flatpak)<found.IndexOf(snap),"Snap must follow Flatpak");
            for (int i=0;i<found.Count;i++)
                Check(found.IndexOf(found[i])==i,"a root is listed twice: "+found[i]);
        }

        // A recorder log in RPT form. The partial tail has no closing bracket, which
        // is what a process stopped mid-batch leaves behind.
        static string RecorderLog(string mode) {
            var text=new StringBuilder();
            long sequence=0;
            var rows=new List<object[]>();
            rows.Add(new object[]{"session",2,Chars("VR"),Chars("Truncation"),8192,new object[]{2026,12,11,19,59,0,0},0.5,true});
            rows.Add(new object[]{"entity",0,0,0,1,Chars("Test subject"),Chars("B_Soldier_F"),true});
            foreach (int at in new int[]{0,10000,10300})
                rows.Add(new object[]{"rm",at,0,12000+at,12000,0,0,0,0,0,10000,0,0,0,10000,0,10000,0});
            foreach (object[] row in rows)
                text.Append("BAR1|").Append(FastReplayJson.Write(new object[]{sequence++,row})).Append('\n');
            string partial="BAR1|"+FastReplayJson.Write(new object[]{sequence,new object[]{"batch",new object[]{new object[]{"rm",9999,0,1}}}});
            if (mode=="complete") {
                text.Append("19:59:10 \"BAR1|[").Append(sequence.ToString(CultureInfo.InvariantCulture)).Append(",[\"\"end\"\",11000,0]]\"\n");
                text.Append("19:59:10 \"BELLUM_RECORDER_HEALTH|END|loss=[]\"\n");
                return text.ToString();
            }
            if (mode=="truncated") {
                text.Append("19:59:10 \"BELLUM_RECORDER_HEALTH|5000|queue=0|staged=0|loss=[]\"\n");
                text.Append("19:59:10 \"BELLUM_RECORDER_HEALTH|10000|queue=0|staged=0|loss=[]\"\n");
            }
            text.Append(partial,0,partial.Length-9);
            return text.ToString();
        }

        static object[] Chars(string value) {
            var list=new List<object>();
            foreach (char c in value) list.Add((int)c);
            return list.ToArray();
        }

        // Decode then export, exactly as the CLI does, and return the export report.
        static Dictionary<string,object> ExportReport(string area,string mode) {
            string source=Path.Combine(area,mode+".rpt");
            File.WriteAllText(source,RecorderLog(mode));
            string decoded=Path.Combine(area,mode+"-decoded");
            var converter=new ReplayConverter();
            converter.Start(source,decoded);
            converter.Finish();
            string[] files=Directory.GetFiles(decoded,"*.aar.gz");
            Check(files.Length==1,"the decoder wrote "+files.Length+" rounds");
            var exporter=new MissionExporter();
            exporter.Start(files[0],Path.Combine(area,mode+"-export"),String.Empty);
            exporter.Finish();
            var report=FastReplayJson.Read(File.ReadAllText(Path.Combine(exporter.Result,"export-report.json"))) as Dictionary<string,object>;
            Check(report!=null,"the export report is not an object");
            return report;
        }

        static Dictionary<string,object> Quality(Dictionary<string,object> report) {
            var quality=report["sourceQuality"] as Dictionary<string,object>;
            Check(quality!=null,"the report has no quality summary");
            return quality;
        }

        static int Duration(Dictionary<string,object> report) {
            return Convert.ToInt32(report["durationMs"],CultureInfo.InvariantCulture);
        }

        static string Chunk(string area,string mode) {
            string[] files=Directory.GetFiles(Path.Combine(area,mode+"-export"),"0.sqf",SearchOption.AllDirectories);
            foreach (string file in files)
                if (file.IndexOf("chunks",StringComparison.Ordinal)>=0) return File.ReadAllText(file);
            Check(false,"the export wrote no first chunk");
            return String.Empty;
        }

        static void TruncationEndsAtHeartbeat(string area) {
            Dictionary<string,object> report=ExportReport(area,"truncated");
            Dictionary<string,object> quality=Quality(report);
            Check(Object.Equals(quality["truncated"],true),"the truncated flag is missing");
            Check(Convert.ToInt32(quality["endedAtMs"],CultureInfo.InvariantCulture)==10000,"endedAtMs is "+quality["endedAtMs"]);
            Check(Object.Equals(quality["reason"],"no-end-marker"),"reason is "+quality["reason"]);
            Check(Object.Equals(quality["complete"],false),"a truncated log reports a clean end");
            Check(Duration(report)==10000,"the replay runs to "+report["durationMs"]+" not the heartbeat");
            string chunk=Chunk(area,"truncated");
            Check(chunk.IndexOf("10000",StringComparison.Ordinal)>=0,"the last state at the heartbeat is missing from the replay");
            Check(chunk.IndexOf("10300",StringComparison.Ordinal)<0,"a state past the heartbeat reached the replay");
        }

        static void TruncationWithoutHeartbeat(string area) {
            Dictionary<string,object> report=ExportReport(area,"nohealth");
            Dictionary<string,object> quality=Quality(report);
            Check(!quality.ContainsKey("truncated"),"a log without a heartbeat was marked truncated");
            Check(!quality.ContainsKey("endedAtMs"),"a log without a heartbeat reported an end time");
            Check(Duration(report)==10300,"the replay runs to "+report["durationMs"]+" not the last row");
        }

        // Folder selection applies the converter's heartbeat rule once no log finished.
        static void SelectionTruncated(string area) {
            string folder=Path.Combine(area,"cut-only");
            Directory.CreateDirectory(folder);
            string log=Path.Combine(folder,"cut.rpt");
            File.WriteAllText(log,"BAR1|[0,[\"session\",2]]\nBAR1|[1,[\"rm\",9000,0,1,1,1]]\n"+
                "19:59:10 \"BELLUM_RECORDER_HEALTH|10000|queue=0|staged=0|loss=[]\"\nBAR1|[2,[\"batch\",[[\"rm\",10100,0,1,1,1]\n");
            Check(Selection.Resolve(folder)==Path.GetFullPath(log),"a truncated log with a heartbeat was not selected");
        }

        static void SelectionStaleHeartbeat(string area) {
            string folder=Path.Combine(area,"cut-stale");
            Directory.CreateDirectory(folder);
            File.WriteAllText(Path.Combine(folder,"stale.rpt"),"BAR1|[0,[\"session\",2]]\nBAR1|[1,[\"rm\",900,0,1,1,1]]\n"+
                "19:59:10 \"BELLUM_RECORDER_HEALTH|100000|queue=0|staged=0|loss=[]\"\n");
            try {
                Selection.Resolve(folder);
            } catch (CliException error) {
                Check(error.Code==CliException.NotFound,"a stale heartbeat exited "+error.Code);
                Check(error.Message.Contains("its last heartbeat at 00:01:40"),"the message reads "+error.Message);
                Check(error.Message.IndexOf("no health marker",StringComparison.Ordinal)<0,"a present heartbeat was reported as a missing health marker: "+error.Message);
                return;
            }
            Check(false,"a heartbeat with no data behind it was accepted");
        }

        static void TruncationComplete(string area) {
            Dictionary<string,object> report=ExportReport(area,"complete");
            Dictionary<string,object> quality=Quality(report);
            Check(!quality.ContainsKey("truncated"),"a complete log carries a truncation field");
            Check(Object.Equals(quality["complete"],true),"a complete log is not complete");
            Check(Duration(report)==11000,"the replay runs to "+report["durationMs"]+" not the end row");
        }

        static string Rows(bool end,bool health) {
            string text="BAR1|[0,[\"session\",2]]\n";
            if (end) text+="19:59:10 \"BAR1|[169,[\"\"end\"\",16394,0]]\"\n";
            if (health) text+="19:59:10 \"BELLUM_RECORDER_HEALTH|END|loss=[]\"\n";
            return text;
        }

        static void Write(string directory,string name,string text) {
            File.WriteAllText(Path.Combine(directory,name),text);
        }

        static void Age(string directory,string name,TimeSpan before) {
            File.SetLastWriteTimeUtc(Path.Combine(directory,name),DateTime.UtcNow.Subtract(before));
        }

        static bool Same(string left,string right) {
            return String.Equals(Path.GetFullPath(left),Path.GetFullPath(right),
                OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal);
        }

        // A host that sets ARMA3_PATH must not change the result of a route test.
        static void WithoutEnvironment(Action body) {
            string previous=Environment.GetEnvironmentVariable("ARMA3_PATH");
            try {
                Environment.SetEnvironmentVariable("ARMA3_PATH",null);
                body();
            } finally {
                Environment.SetEnvironmentVariable("ARMA3_PATH",previous);
            }
        }

        static string MakeGame(string parent,string name,string addons,bool probe) {
            string game=Path.Combine(parent,name);
            string folder=Path.Combine(game,addons);
            Directory.CreateDirectory(folder);
            if (probe) File.WriteAllBytes(Path.Combine(folder,"anims_f_data.pbo"),new byte[]{1});
            return game;
        }
    }
}
