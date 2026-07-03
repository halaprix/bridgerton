import { useReadContract } from 'wagmi'
import { routerAbi, STATUS_LABELS } from '../routerAbi'
import { CHAINS } from '../chains'
import { StatusBadge } from './StatusBadge'

interface MessageStatusProps {
  messageId: `0x${string}`
  srcChainId: number
  dstChainId: number
}

export function MessageStatus({ messageId, srcChainId, dstChainId }: MessageStatusProps) {
  const sourceChain = CHAINS.find(c => c.chainId === srcChainId) ?? CHAINS[0]
  const destChain = CHAINS.find(c => c.chainId === dstChainId) ?? CHAINS[1]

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

  // Derive display status with precedence
  let displayStatus: 'Pending' | 'Delivered' | 'Acknowledged' | 'Unknown' = 'Unknown'
  let sourceLabel = '—'
  let destLabel = '—'

  if (!sourceError && sourceStatus !== undefined) {
    sourceLabel = STATUS_LABELS[sourceStatus] || 'Unknown'
    if (sourceStatus === 3) {
      displayStatus = 'Acknowledged'
    }
  }

  if (!destError && destStatus !== undefined) {
    destLabel = STATUS_LABELS[destStatus] || 'Unknown'
    if (displayStatus !== 'Acknowledged' && destStatus === 2) {
      displayStatus = 'Delivered'
    }
  }

  if (!sourceError && sourceStatus !== undefined && displayStatus !== 'Acknowledged' && displayStatus !== 'Delivered') {
    if (sourceStatus === 1) {
      displayStatus = 'Pending'
    }
  }

  // Handle loading: show 'Pending' while first reads are in flight if we know the message was just sent
  if ((sourceLoading || destLoading) && displayStatus === 'Unknown') {
    displayStatus = 'Pending'
  }

  // Handle errors
  if (sourceError || destError) {
    const errorMessage = (sourceError as any)?.message || (destError as any)?.message || 'Read error'
    return <p style={{ color: '#ef4444', fontSize: '0.875rem' }}>{errorMessage}</p>
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
      <StatusBadge status={displayStatus} />
      <p style={{ fontSize: '0.875rem', opacity: 0.7, margin: 0 }}>
        source: {sourceLabel} / destination: {destLabel}
      </p>
    </div>
  )
}
