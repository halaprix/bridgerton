import React, { useState, useEffect, useMemo, useRef } from 'react';
import {
  useAccount,
  useSwitchChain,
  useReadContract,
  useWriteContract,
  useWaitForTransactionReceipt,
} from 'wagmi';
import { isAddress, stringToHex, formatEther, parseEventLogs } from 'viem';
import { CHAINS } from '../chains';
import { routerAbi, adapterAbi } from '../routerAbi';

export interface SendFormProps {
  onSent(info: { messageId: `0x${string}`; srcChainId: number; dstChainId: number }): void;
}

export function SendForm({ onSent }: SendFormProps) {
  const { chain } = useAccount();
  const { switchChain } = useSwitchChain();

  const [sourceChainId, setSourceChainId] = useState<number>(CHAINS[0].chainId);
  const [receiver, setReceiver] = useState<string>('');
  const [message, setMessage] = useState<string>('');
  const [selectedAdapter, setSelectedAdapter] = useState<string>('');

  const dstChain = useMemo(
    () => CHAINS.find((c) => c.chainId !== sourceChainId) ?? CHAINS[1],
    [sourceChainId]
  );
  const dstChainId = dstChain.chainId;

  const sourceChainObj = useMemo(
    () => CHAINS.find((c) => c.chainId === sourceChainId) ?? CHAINS[0],
    [sourceChainId]
  );

  const adaptersMap: Record<string, string> = useMemo(() => {
    const raw = import.meta.env[`VITE_ADAPTERS_${sourceChainId}`];
    if (!raw) return {};
    try {
      const parsed = JSON.parse(raw);
      if (typeof parsed === 'object' && parsed !== null) {
        return parsed as Record<string, string>;
      }
    } catch {
      return {};
    }
    return {};
  }, [sourceChainId]);

  const adapterEntries = Object.entries(adaptersMap);

  useEffect(() => {
    if (adapterEntries.length > 0) {
      if (!selectedAdapter || !Object.values(adaptersMap).includes(selectedAdapter)) {
        setSelectedAdapter(adapterEntries[0][1]);
      }
    } else {
      setSelectedAdapter('');
    }
  }, [adaptersMap, adapterEntries, selectedAdapter]);

  const isValidReceiver = isAddress(receiver);
  const isValidAdapter = isAddress(selectedAdapter);
  const isWrongNetwork = Boolean(chain && chain.id !== sourceChainId);

  const { data: feeData, isLoading: isFeeLoading } = useReadContract({
    address: isValidAdapter ? (selectedAdapter as `0x${string}`) : undefined,
    abi: adapterAbi,
    functionName: 'estimateFee',
    args: isValidAdapter ? [BigInt(dstChainId), '0x'] : undefined,
    query: {
      enabled: Boolean(isValidAdapter),
    },
  });

  const { writeContract, data: txHash, isPending: isWritePending, error: writeError } = useWriteContract();

  const { data: receipt, isLoading: isWaitLoading, error: waitError } = useWaitForTransactionReceipt({
    hash: txHash,
  });

  const processedHashRef = useRef<string | null>(null);

  useEffect(() => {
    if (receipt && receipt.transactionHash !== processedHashRef.current) {
      processedHashRef.current = receipt.transactionHash;
      try {
        const logs = parseEventLogs({
          abi: routerAbi,
          logs: receipt.logs,
          eventName: 'MessageSent',
        });
        if (logs.length > 0) {
          const messageId = logs[0].args.messageId;
          onSent({ messageId, srcChainId: sourceChainId, dstChainId });
        }
      } catch (err) {
        console.error('Error parsing MessageSent event:', err);
      }
    }
  }, [receipt, sourceChainId, dstChainId, onSent]);

  const isPending = isWritePending || isWaitLoading;
  const isSubmitDisabled = !isValidReceiver || !isValidAdapter || isPending || isWrongNetwork;
  const txError = writeError || waitError;

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (isSubmitDisabled) return;

    const payload = stringToHex(message);
    const fee = feeData ?? 0n;

    writeContract({
      address: sourceChainObj.router,
      abi: routerAbi,
      functionName: 'sendMessage',
      args: [BigInt(dstChainId), receiver as `0x${string}`, payload, selectedAdapter as `0x${string}`],
      value: fee,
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
        <select id="dstChainSelect" disabled value={dstChainId}>
          {CHAINS.map((c) => (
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
        <label htmlFor="adapterSelect">Adapter</label>
        {adapterEntries.length > 0 ? (
          <select
            id="adapterSelect"
            value={selectedAdapter}
            onChange={(e) => setSelectedAdapter(e.target.value)}
            disabled={isPending}
          >
            {adapterEntries.map(([name, address]) => (
              <option key={address} value={address}>
                {name}
              </option>
            ))}
          </select>
        ) : (
          <p className="hint-text">No adapters configured for this chain</p>
        )}
      </div>

      <div className="form-group">
        <p className="fee-display">
          estimated fee: {feeData !== undefined ? `${formatEther(feeData)} ETH` : isFeeLoading ? 'Loading...' : '0 ETH'}
        </p>
      </div>

      <button type="submit" disabled={isSubmitDisabled}>
        {isPending ? 'Sending...' : 'Send Message'}
      </button>

      {txError && <p className="error-text">{txError.message}</p>}
    </form>
  );
}
