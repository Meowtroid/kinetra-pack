import pl.skidam.automodpack_core.GlobalVariables;
import pl.skidam.automodpack_core.config.Jsons;
import pl.skidam.automodpack_loader_core.client.ModpackUpdater;
import java.net.InetSocketAddress;
import java.nio.file.Path;
import java.util.Set;
public class TrustChecks {
 public static void main(String[] args) throws Exception {
  var addr=new Jsons.ModpackAddresses(InetSocketAddress.createUnresolved("kinetralabs.mine.gg",10022),InetSocketAddress.createUnresolved("kinetralabs.mine.gg",25565),true);
  GlobalVariables.knownHosts=new Jsons.KnownHostsFields();
  GlobalVariables.knownHosts.hosts=new java.util.HashMap<>();
  var updater=new ModpackUpdater(null,addr,null,Path.of("test-pack"));
  var field=ModpackUpdater.class.getDeclaredField("unverifiedJarFiles");field.setAccessible(true);field.set(updater,Set.of("custom-jar"));
  var check=ModpackUpdater.class.getDeclaredMethod("hasUnverifiedJars");check.setAccessible(true);
  if(!(boolean)check.invoke(updater)) throw new AssertionError("Unknown certificate silently trusted");
  GlobalVariables.knownHosts.hosts.put("kinetralabs.mine.gg",args[0]);
  if((boolean)check.invoke(updater)) throw new AssertionError("Pinned server still asks about custom jars");
  addr.hostAddress=InetSocketAddress.createUnresolved("other.example",10022);
  if(!(boolean)check.invoke(updater)) throw new AssertionError("Other server silently trusted");
  addr.hostAddress=InetSocketAddress.createUnresolved("kinetralabs.mine.gg",10023);
  if(!(boolean)check.invoke(updater)) throw new AssertionError("Other port silently trusted");
  addr.hostAddress=InetSocketAddress.createUnresolved("kinetralabs.mine.gg",10022);
  GlobalVariables.knownHosts.hosts.put("kinetralabs.mine.gg","wrong");
  if(!(boolean)check.invoke(updater)) throw new AssertionError("Changed certificate silently trusted");
  System.out.println("Updater trust checks passed: pinned host, wrong host, wrong port, absent and changed certificate.");
 }
}
