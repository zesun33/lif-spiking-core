"""Compatibility import. The shared package is the single implementation."""
from hw_verification.vip.lif.lif_sequences import (
    TileConfigSequence,
    PoissonCRVSequence,
    DirectedCornerCoverageSequence,
)

__all__ = ['TileConfigSequence', 'PoissonCRVSequence', 'DirectedCornerCoverageSequence']
