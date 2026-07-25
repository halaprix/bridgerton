import { useReadContract } from 'wagmi'
import { routerAbi, STATUS_LABELS } from '../routerAbi'
import { chainFor } from '../chains'
import { deriveDisplayStatus } from '../status'
import { StatusBadge } from './StatusBadge'

interface MessageStatusProps {
  messageId: `0x${string}`
  srcChainId: number
  dstChainId: number
  threshold: number
}

export function MessageStatus({ messageId, srcChainId, dstChainId, threshold }: MessageStatusProps) {
  const sourceChain = chainFor(srcChainId)
  const destChain = chainFor(dstChainId)

  const { data: sourceStatus, isLoading: sourceLoading, error: sourceError } = useReadContract({
    abi: routerAbi,
    address: sourceChain.router,
    functionName: 'statusOf',
    args: [messageId],
    chainId: srcChainId,
    query: { refetchInterval: 5000 },
  })

  const { data: destStatus, isLoading: destLoading, error: destError } = useReadContract({
    abi: routerAbi,
    address: destChain.router,
    functionName: 'statusOf',
    args: [messageId],
    chainId: dstChainId,
    query: { refetchInterval: 5000 },
  })

  const { data: deliveryCount } = useReadContract({
    abi: routerAbi,
    address: destChain.router,
    functionName: 'deliveryCountOf',
    args: [messageId],
    chainId: dstChainId,
    query: { refetchInterval: 5000 },
  })

  if (sourceError || destError) {
    const errorMessage = (sourceError as any)?.message || (destError as any)?.message || 'Read error'
    return <p style={{ color: '#ef4444', fontSize: '0.875rem' }}>{errorMessage}</p>
  }

  const derived = deriveDisplayStatus({
    sourceStatus: sourceStatus === undefined ? undefined : Number(sourceStatus),
    destStatus: destStatus === undefined ? undefined : Number(destStatus),
    deliveryCount: deliveryCount === undefined ? undefined : Number(deliveryCount),
    threshold,
    loading: sourceLoading || destLoading,
  })

  const sourceLabel = sourceStatus === undefined ? '—' : STATUS_LABELS[Number(sourceStatus)] || 'Unknown'
  const destLabel = destStatus === undefined ? '—' : STATUS_LABELS[Number(destStatus)] || 'Unknown'
  const bridgeProgress =
    deliveryCount === undefined ? '' : ` / bridges delivered: ${Number(deliveryCount)} of ${threshold}`

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
      <StatusBadge status={derived.status} progress={derived.progress} />
      <p style={{ fontSize: '0.875rem', opacity: 0.7, margin: 0 }}>
        source: {sourceLabel} / destination: {destLabel}
        {bridgeProgress}
      </p>
    </div>
  )
}
