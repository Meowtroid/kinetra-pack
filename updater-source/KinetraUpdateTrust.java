package labs.kinetra.updater;
import pl.skidam.automodpack_core.GlobalVariables;
import pl.skidam.automodpack_core.config.Jsons;
public final class KinetraUpdateTrust {
    private KinetraUpdateTrust() {}
    public static boolean allows(Jsons.ModpackAddresses addresses) {
        if(addresses==null || addresses.hostAddress==null || GlobalVariables.knownHosts==null
                || GlobalVariables.knownHosts.hosts==null) return false;
        String host=addresses.hostAddress.getHostString();
        return "kinetralabs.mine.gg".equalsIgnoreCase(host) && addresses.hostAddress.getPort()==10022
                && "a52c842cd9c9f9fb3b3cd0471aac88c29e58751e027fef161cf0531a3e616784".equals(GlobalVariables.knownHosts.hosts.get("kinetralabs.mine.gg"));
    }
}
