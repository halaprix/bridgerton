import type { DisplayStatus } from '../status'

interface StatusBadgeProps {
  status: DisplayStatus
  progress?: { count: number; threshold: number }
}

export function StatusBadge({ status, progress }: StatusBadgeProps) {
  const dotClass = {
    'Pending': 'dot-pending',
    'Delivering': 'dot-pending',
    'Delivered': 'dot-delivered',
    'Acknowledged': 'dot-acknowledged',
    'Unknown': 'dot-pending',
  }[status]

  const label =
    status === 'Delivering' && progress ? `Delivering (${progress.count}/${progress.threshold})` : status

  return (
    <span>
      <span className={dotClass} />
      {label}
    </span>
  )
}
