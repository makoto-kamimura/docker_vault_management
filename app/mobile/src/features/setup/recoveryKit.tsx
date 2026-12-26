import { useEffect } from 'react';
import { t } from '../../i18n';
import { nav } from '../../lib/nav';
import { useSetupDraft } from '../../state/setupDraft';
import { useSession } from '../session/SessionProvider';
import { KitView } from './KitView';

export function RecoveryKitScreen() {
  const { core } = useSession();
  const draft = useSetupDraft();
  const key = draft.recoveryKey;

  // No key in memory (e.g. app restarted): nothing to show here, leave the flow.
  useEffect(() => {
    if (key === null) nav.replace('/setup/biometrics');
  }, [key]);

  if (key === null) return null;

  const finish = () => {
    // The key leaves memory as soon as the user confirmed having written it down.
    draft.setRecoveryKey(null);
    // Make sure VaultCore is reachable for the next step even if state changed meanwhile.
    void core.getLockState();
    nav.replace('/setup/biometrics');
  };

  return (
    <KitView
      kit={{ serverUrl: draft.serverUrl, accountName: draft.accountName, recoveryKey: key }}
      title={t('setup.kit.title')}
      showKeyLabel
      doneTestID="kit-continue"
      onDone={finish}
    />
  );
}
