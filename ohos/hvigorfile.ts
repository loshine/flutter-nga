import fs from 'fs';
import path from 'path';
import { HvigorNode, HvigorPlugin, Json5Reader } from '@ohos/hvigor';
import { appTasks, OhosAppContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { flutterHvigorPlugin } from 'flutter-hvigor-plugin';

function localSigningPlugin(): HvigorPlugin {
    return {
        pluginId: 'local-signing-plugin',
        apply(rootNode: HvigorNode) {
            rootNode.afterNodeEvaluate(() => {
                const signConfigPath = path.join(__dirname, '.sign', 'sign-config.json5');
                if (!fs.existsSync(signConfigPath)) {
                    return;
                }
                const appContext = rootNode.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext;
                const buildProfileOpt = appContext.getBuildProfileOpt();
                if (buildProfileOpt.app.signingConfigs && buildProfileOpt.app.signingConfigs.length > 0) {
                    return;
                }
                const signObj = Json5Reader.getJson5Obj(signConfigPath);
                if (Array.isArray(signObj?.signingConfigs) && signObj.signingConfigs.length > 0) {
                    buildProfileOpt.app.signingConfigs = signObj.signingConfigs;
                    appContext.setBuildProfileOpt(buildProfileOpt);
                }
            });
        }
    };
}

export default {
    system: appTasks,  /* Built-in plugin of Hvigor. It cannot be modified. */
    plugins: [
        flutterHvigorPlugin(path.dirname(__dirname)),
        localSigningPlugin()
    ]         /* Custom plugin to extend the functionality of Hvigor. */
}