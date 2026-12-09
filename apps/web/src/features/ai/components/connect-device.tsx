"use client";

import { Banner } from "@astryxdesign/core/Banner";
import { Button } from "@astryxdesign/core/Button";
import { CodeBlock } from "@astryxdesign/core/CodeBlock";
import { Heading } from "@astryxdesign/core/Heading";
import { HStack } from "@astryxdesign/core/HStack";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";
import { BUILD_PROVIDERS, type BuildProvider } from "@meld/contracts";
import Image from "next/image";
import { useEffect, useRef } from "react";
import { PROVIDER_MARK, type AIConnectionDevice } from "./ai-connection-setup";
import { SetupProgress } from "./provider-setup-progress";
import {
  PAIRING_COMMAND,
  providerLabel,
  usePairingCode,
} from "./use-pairing-code";
import { useProviderSetup } from "./use-provider-setup";

const OPEN_SOURCE_KEY_HINT =
  "Add your OpenRouter key in the Orion Mac app → Settings → AI connections, then press Connect.";

// Never offers deepseek: it answers content tasks but cannot build.
function ProviderConnectRow({
  provider,
  isDisabled,
  isLoading,
  onConnect,
}: {
  provider: BuildProvider;
  isDisabled?: boolean;
  isLoading: boolean;
  onConnect: () => void;
}) {
  return (
    <VStack gap={1}>
      <HStack gap={2} align="center">
        <Image src={PROVIDER_MARK[provider]} alt="" width={20} height={20} />
        <Button
          label={`Connect ${providerLabel(provider)}`}
          variant="secondary"
          isDisabled={isDisabled}
          isLoading={isLoading}
          onClick={onConnect}
        />
      </HStack>
      {provider === "opencode" ? (
        <Text type="supporting">{OPEN_SOURCE_KEY_HINT}</Text>
      ) : null}
    </VStack>
  );
}

export function ConnectDevice({
  devices = [],
  fakePairingCode,
  autoConnect = null,
}: {
  devices?: AIConnectionDevice[];
  fakePairingCode?: string;
  autoConnect?: BuildProvider | null;
}) {
  const activeDevice = devices.at(0) ?? null;

  if (activeDevice) {
    return <AddProviderToDevice device={activeDevice} autoConnect={autoConnect} />;
  }

  return <PairNewDevice fakePairingCode={fakePairingCode} />;
}

// The Mac is already paired, so a second provider must be added to *this*
// device via create_provider_setup_request — never a fresh pairing code, which
// the single-Mac redeem RPC treats as a device replacement and would revoke the
// already-connected provider's device.
function AddProviderToDevice({
  device,
  autoConnect,
}: {
  device: AIConnectionDevice;
  autoConnect: BuildProvider | null;
}) {
  const { setup, creatingProvider, createError, createSetup } =
    useProviderSetup();

  // ?connect=<provider> starts that setup once. The ref survives React strict
  // mode's double effect run so the Mac is never asked twice.
  const autoStarted = useRef(false);
  useEffect(() => {
    if (!autoConnect || autoStarted.current) return;
    autoStarted.current = true;
    void createSetup(device.id, autoConnect);
  }, [autoConnect, createSetup, device.id]);

  const showProgress = setup !== null && setup.status !== "cancelled";

  return (
    <VStack gap={6} width="100%">
      <VStack gap={2}>
        <Heading level={2}>Connect a provider</Heading>
        <Text type="supporting">
          Add a coding AI to {device.name}. Provider login opens in that
          provider&apos;s own tool on your Mac. They can all stay connected
          at once — pick which one builds when you post.
        </Text>
        <VStack gap={3}>
          {BUILD_PROVIDERS.map((provider) => (
            <ProviderConnectRow
              key={provider}
              provider={provider}
              isDisabled={creatingProvider !== null}
              isLoading={creatingProvider === provider}
              onConnect={() => void createSetup(device.id, provider)}
            />
          ))}
        </VStack>
      </VStack>

      {createError ? (
        <Banner
          status="error"
          title="Could not start setup"
          description={createError}
        />
      ) : null}

      {showProgress && setup ? (
        <SetupProgress
          setup={setup}
          onRetry={() => void createSetup(device.id, setup.provider)}
          isRetrying={creatingProvider !== null}
        />
      ) : null}

      <ConnectorDisclosure />
    </VStack>
  );
}

function PairNewDevice({ fakePairingCode }: { fakePairingCode?: string }) {
  const {
    selectedProvider,
    pairingCode,
    isLoading,
    error,
    remainingSeconds,
    isExpired,
    generatePairingCode,
  } = usePairingCode(fakePairingCode);

  return (
    <VStack gap={6} width="100%">
      <VStack gap={2}>
        <Heading level={2}>Connect this Mac</Heading>
        <Text type="supporting">
          Choose the provider you want Meld to run on this device.
          Provider login happens separately in that provider&apos;s own
          tool.
        </Text>
        <VStack gap={3}>
          {BUILD_PROVIDERS.map((provider) => (
            <ProviderConnectRow
              key={provider}
              provider={provider}
              isLoading={isLoading && selectedProvider === provider}
              onConnect={() => generatePairingCode(provider)}
            />
          ))}
        </VStack>
      </VStack>

      {error ? (
        <Banner
          status="error"
          title="Could not generate a pairing code"
          description={error}
        />
      ) : null}

      {pairingCode && !isExpired ? (
        <VStack gap={3}>
          <VStack gap={1}>
            <Text type="label">
              {providerLabel(pairingCode.provider)} pairing code
            </Text>
            <Text
              type="display-3"
              weight="bold"
              data-testid="pairing-code"
            >
              {pairingCode.code}
            </Text>
            <Text type="supporting">
              Expires in {remainingSeconds} seconds.
            </Text>
          </VStack>
          <CodeBlock
            code={`${PAIRING_COMMAND} ${pairingCode.code}`}
            language="bash"
            title="Terminal"
            hasLineNumbers={false}
            width="100%"
            data-testid="pairing-command"
          />
        </VStack>
      ) : null}

      {pairingCode && isExpired ? (
        <VStack gap={2} data-testid="expired-pairing-code">
          <Text type="supporting">
            This pairing code has expired.
          </Text>
          <Button
            label="Generate a new code"
            variant="primary"
            isLoading={isLoading}
            onClick={() => generatePairingCode(pairingCode.provider)}
          />
        </VStack>
      ) : null}

      <ConnectorDisclosure />
    </VStack>
  );
}

function ConnectorDisclosure() {
  return (
    <VStack gap={3} data-testid="connector-disclosure">
      <Banner
        status="info"
        title="What the connector installs"
        description={
          <VStack gap={2}>
            <Text>
              Meld installs under ~/Library/Application Support/Meld/,
              runs in the background, and restarts at login. Its device
              credential is stored in the macOS Keychain.
            </Text>
            <Text>
              Provider login happens separately in the provider&apos;s
              own tool. No Xcode, no Homebrew, no sudo, and no open
              Terminal after setup are required.
            </Text>
            <Text>
              To pause it, stop the connector. To remove it completely,
              run pnpm --filter @meld/connector cli -- uninstall.
            </Text>
          </VStack>
        }
      />
    </VStack>
  );
}
