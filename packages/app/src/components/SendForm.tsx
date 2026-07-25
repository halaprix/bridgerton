import React, { useState, useEffect, useMemo, useRef } from 'react';
import {
  useAccount,
  useSwitchChain,
  useReadContracts,
  useWriteContract,
  useWaitForTransactionReceipt,
} from 'wagmi';
import { isAddress, stringToHex, formatEther, parseEventLogs } from 'viem';
import { CHAINS, adaptersFor } from '../chains';
import { routerAbi, adapterAbi } from '../routerAbi';
import { clampThreshold, sumFees } from '../quorum';

/** Everything the status view and retry flow need to know about a sent message. */
export interface SentMessageInfo {
  messageId: `0x${string}`;
  srcChainId: number;
  dstChainId: number;
  threshold: number;
  adapters: `0x${string}`[];
  message: {
    srcChainId: bigint;
    dstChainId: bigint;
    sender: `0x${string}`;
    receiver: `0x${string}`;
    nonce: bigint;
    quorum: number;
    payload: `0x${string}`;
  };
}

export interface SendFormProps {
  onSent(info: SentMessageInfo): void;
}

export function SendForm({ onSent }: SendFormProps) {
  const { address, chain } = useAccount();
  const { switchChain } = useSwitchChain();

  const [sourceChainId, setSourceChainId] = useState<number>(CHAINS[0].chainId);
  const [dstChainId, setDstChainId] = useState<number>(
    CHAINS.find((c) => c.chainId !== CHAINS[0].chainId)?.chainId ?? CHAINS[0].chainId
  );
  const [receiver, setReceiver] = useState<string>('');
  const [message, setMessage] = useState<string>('');
  const [selectedAdapters, setSelectedAdapters] = useState<`0x${string}`[]>([]);
  const [thresholdInput, setThresholdInput] = useState<number>(1);

  const destinationOptions = CHAINS.filter((c) => c.chainId !== sourceChainId);

  const sourceChainObj = useMemo(
    () => CHAINS.find((c) => c.chainId === sourceChainId) ?? CHAINS[0],
    [sourceChainId]
  );

  const adaptersMap = useMemo(() => adaptersFor(sourceChainId), [sourceChainId]);
  const adapterEntries = Object.entries(adaptersMap) as Array<[string, `0x${string}`]>;

  // Keep the destination valid and the adapter selection scoped to the source chain.
  useEffect(() => {
    if (dstChainId === sourceChainId) {
      setDstChainId(destinationOptions[0]?.chainId ?? sourceChainId);
    }
    setSelectedAdapters((current) => {
      const valid = current.filter((a) => Object.values(adaptersMap).includes(a));
      if (valid.length > 0) return valid;
      const first = adapterEntries[0]?.[1];
      return first ? [first] : [];
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [sourceChainId]);

  const threshold = clampThreshold(thresholdInput, selectedAdapters.length);

  const isValidReceiver = isAddress(receiver);
  const isWrongNetwork = Boolean(chain && chain.id !== sourceChainId);

  const feeReads = useReadContracts({
    contracts: selectedAdapters.map((adapter) => ({
      address: adapter,
      abi: adapterAbi,
      functionName: 'estimateFee' as const,
      args: [BigInt(dstChainId), '0x'] as const,
      chainId: sourceChainId,
    })),
    query: { enabled: selectedAdapters.length > 0 },
  });

  const fees: bigint[] | undefined = feeReads.data?.every((r) => r.status === 'success')
    ? feeReads.data.map((r) => r.result as bigint)
    : undefined;
  const totalFee = fees ? sumFees(fees) : undefined;

  const { writeContract, data: txHash, isPending: isWritePending, error: writeError } = useWriteContract();

  const { data: receipt, isLoading: isWaitLoading, error: waitError } = useWaitForTransactionReceipt({
    hash: txHash,
  });

  const processedHashRef = useRef<string | null>(null);
  const sentContextRef = useRef<{
    receiver: `0x${string}`;
    payload: `0x${string}`;
    adapters: `0x${string}`[];
    threshold: number;
    srcChainId: number;
    dstChainId: number;
    sender: `0x${string}`;
  } | null>(null);

  useEffect(() => {
    const context = sentContextRef.current;
    if (receipt && context && receipt.transactionHash !== processedHashRef.current) {
      processedHashRef.current = receipt.transactionHash;
      try {
        const logs = parseEventLogs({
          abi: routerAbi,
          logs: receipt.logs,
          eventName: 'MessageSent',
        });
        if (logs.length > 0) {
          const { messageId, nonce } = logs[0].args;
          onSent({
            messageId,
            srcChainId: context.srcChainId,
            dstChainId: context.dstChainId,
            threshold: context.threshold,
            adapters: context.adapters,
            message: {
              srcChainId: BigInt(context.srcChainId),
              dstChainId: BigInt(context.dstChainId),
              sender: context.sender,
              receiver: context.receiver,
              nonce,
              quorum: context.threshold,
              payload: context.payload,
            },
          });
        }
      } catch (err) {
        console.error('Error parsing MessageSent event:', err);
      }
    }
  }, [receipt, onSent]);

  const isPending = isWritePending || isWaitLoading;
  const isSubmitDisabled =
    !isValidReceiver ||
    selectedAdapters.length === 0 ||
    fees === undefined ||
    !address ||
    isPending ||
    isWrongNetwork;
  const txError = writeError || waitError;

  const toggleAdapter = (adapter: `0x${string}`) => {
    setSelectedAdapters((current) =>
      current.includes(adapter) ? current.filter((a) => a !== adapter) : [...current, adapter]
    );
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (isSubmitDisabled || !fees || !address) return;

    const payload = stringToHex(message);
    sentContextRef.current = {
      receiver: receiver as `0x${string}`,
      payload,
      adapters: selectedAdapters,
      threshold,
      srcChainId: sourceChainId,
      dstChainId,
      sender: address,
    };

    writeContract({
      address: sourceChainObj.router,
      abi: routerAbi,
      functionName: 'sendMessage',
      args: [BigInt(dstChainId), receiver as `0x${string}`, payload, selectedAdapters, threshold, fees],
      value: sumFees(fees),
      chainId: sourceChainId,
    });
  };

  return (
    <form onSubmit={handleSubmit}>
      <div className="form-group">
        <label htmlFor="sourceChainSelect">Source Chain</label>
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
          <select
            id="sourceChainSelect"
            value={sourceChainId}
            onChange={(e) => setSourceChainId(Number(e.target.value))}
            disabled={isPending}
          >
            {CHAINS.map((c) => (
              <option key={c.chainId} value={c.chainId}>
                {c.name}
              </option>
            ))}
          </select>
          {isWrongNetwork && (
            <button
              type="button"
              className="switch-net-btn"
              onClick={() => switchChain({ chainId: sourceChainId })}
            >
              Switch network
            </button>
          )}
        </div>
      </div>

      <div className="form-group">
        <label htmlFor="dstChainSelect">Destination Chain</label>
        <select
          id="dstChainSelect"
          value={dstChainId}
          onChange={(e) => setDstChainId(Number(e.target.value))}
          disabled={isPending || destinationOptions.length === 0}
        >
          {destinationOptions.map((c) => (
            <option key={c.chainId} value={c.chainId}>
              {c.name}
            </option>
          ))}
        </select>
      </div>

      <div className="form-group">
        <label htmlFor="receiverInput">Receiver Address</label>
        <input
          id="receiverInput"
          type="text"
          placeholder="0x..."
          value={receiver}
          onChange={(e) => setReceiver(e.target.value)}
          disabled={isPending}
        />
        {receiver.length > 0 && !isValidReceiver && (
          <span className="error-text">Invalid Ethereum address</span>
        )}
      </div>

      <div className="form-group">
        <label htmlFor="messageInput">Message</label>
        <textarea
          id="messageInput"
          placeholder="Enter message..."
          value={message}
          onChange={(e) => setMessage(e.target.value)}
          disabled={isPending}
        />
      </div>

      <div className="form-group">
        <label>Bridges</label>
        {adapterEntries.length > 0 ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '0.25rem' }}>
            {adapterEntries.map(([name, adapter]) => (
              <label key={adapter} style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                <input
                  type="checkbox"
                  checked={selectedAdapters.includes(adapter)}
                  onChange={() => toggleAdapter(adapter)}
                  disabled={isPending}
                />
                {name}
              </label>
            ))}
          </div>
        ) : (
          <p className="hint-text">No adapters configured for this chain</p>
        )}
      </div>

      <div className="form-group">
        <label htmlFor="thresholdInput">Delivery quorum (of {selectedAdapters.length} selected)</label>
        <input
          id="thresholdInput"
          type="number"
          min={1}
          max={Math.max(selectedAdapters.length, 1)}
          value={threshold || 1}
          onChange={(e) => setThresholdInput(Number(e.target.value))}
          disabled={isPending || selectedAdapters.length === 0}
        />
        {selectedAdapters.length > 0 && (
          <span className="hint-text">
            Executes after {threshold} of {selectedAdapters.length} bridges deliver
          </span>
        )}
      </div>

      <div className="form-group">
        <p className="fee-display">
          estimated fee:{' '}
          {totalFee !== undefined
            ? `${formatEther(totalFee)} ETH`
            : feeReads.isLoading
              ? 'Loading...'
              : '0 ETH'}
        </p>
      </div>

      <button type="submit" disabled={isSubmitDisabled}>
        {isPending ? 'Sending...' : 'Send Message'}
      </button>

      {txError && <p className="error-text">{txError.message}</p>}
    </form>
  );
}
