import { useMemo, useState } from 'react'
import { useAccount, useReadContract, useSwitchChain, useWriteContract, useWaitForTransactionReceipt } from 'wagmi'
import { formatEther } from 'viem'
import { adaptersFor, chainFor } from '../chains'
import { routerAbi, adapterAbi } from '../routerAbi'
import type { SentMessageInfo } from './SendForm'

interface RetryButtonProps {
  sent: SentMessageInfo
}

/**
 * Offers a manual retry through an adapter that has not carried the message yet.
 * Enabled while the source router still reports Sent and the destination quorum is unmet —
 * exactly the state the keeper's automatic failover targets; this is the by-hand fallback.
 */
export function RetryButton({ sent }: RetryButtonProps) {
  const { chain } = useAccount()
  const { switchChain } = useSwitchChain()
  const sourceChain = chainFor(sent.srcChainId)
  const destChain = chainFor(sent.dstChainId)

  const { data: sourceStatus } = useReadContract({
    abi: routerAbi,
    address: sourceChain.router,
    functionName: 'statusOf',
    args: [sent.messageId],
    chainId: sent.srcChainId,
    query: { refetchInterval: 5000 },
  })

  const { data: deliveryCount } = useReadContract({
    abi: routerAbi,
    address: destChain.router,
    functionName: 'deliveryCountOf',
    args: [sent.messageId],
    chainId: sent.dstChainId,
    query: { refetchInterval: 5000 },
  })

  const unusedAdapters = useMemo(() => {
    const used = new Set(sent.adapters.map((a) => a.toLowerCase()))
    return Object.entries(adaptersFor(sent.srcChainId)).filter(([, address]) => !used.has(address.toLowerCase()))
  }, [sent])

  const [selectedAdapter, setSelectedAdapter] = useState<`0x${string}` | ''>('')
  const adapter = selectedAdapter || unusedAdapters[0]?.[1] || ''

  const { data: fee } = useReadContract({
    abi: adapterAbi,
    address: adapter || undefined,
    functionName: 'estimateFee',
    args: [BigInt(sent.dstChainId), '0x'],
    chainId: sent.srcChainId,
    query: { enabled: Boolean(adapter) },
  })

  const { writeContract, data: txHash, isPending: isWritePending, error: writeError } = useWriteContract()
  const { isLoading: isWaitLoading } = useWaitForTransactionReceipt({ hash: txHash })

  const isStalled =
    Number(sourceStatus ?? 0) === 1 && deliveryCount !== undefined && Number(deliveryCount) < sent.threshold
  const isWrongNetwork = Boolean(chain && chain.id !== sent.srcChainId)
  const isPending = isWritePending || isWaitLoading

  if (!isStalled || unusedAdapters.length === 0) {
    return null
  }

  const handleRetry = () => {
    if (!adapter || fee === undefined) return
    writeContract({
      address: sourceChain.router,
      abi: routerAbi,
      functionName: 'retryMessage',
      args: [sent.message, adapter],
      value: fee,
      chainId: sent.srcChainId,
    })
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
      <p className="hint-text" style={{ margin: 0 }}>
        Delivery is stalled below quorum. Retry via another bridge:
      </p>
      <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
        <select
          value={adapter}
          onChange={(e) => setSelectedAdapter(e.target.value as `0x${string}`)}
          disabled={isPending}
        >
          {unusedAdapters.map(([name, address]) => (
            <option key={address} value={address}>
              {name}
            </option>
          ))}
        </select>
        {isWrongNetwork ? (
          <button type="button" className="switch-net-btn" onClick={() => switchChain({ chainId: sent.srcChainId })}>
            Switch network
          </button>
        ) : (
          <button type="button" onClick={handleRetry} disabled={isPending || fee === undefined}>
            {isPending ? 'Retrying...' : `Retry${fee !== undefined ? ` (${formatEther(fee)} ETH)` : ''}`}
          </button>
        )}
      </div>
      {writeError && <p className="error-text">{writeError.message}</p>}
    </div>
  )
}
