"""Compatibility import. The shared package is the single implementation."""
from hw_verification.vip.lif.lif_coverage import (
    sample_stimulus_coverage,
    sample_egress_coverage,
    get_coverage_summary,
)

__all__ = ['sample_stimulus_coverage', 'sample_egress_coverage', 'get_coverage_summary']
