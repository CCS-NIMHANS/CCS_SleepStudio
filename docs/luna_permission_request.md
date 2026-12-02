# Draft: request to the Luna authors

**To:** Luna maintainers (contact via https://zzz.nyspi.org/luna/ or the `remnrem/luna-base` repository)
**Subject:** Redistribution of a Rust port of POPS and the `s2` model files in CCS Sleep Studio (MIT)

Dear Dr Purcell and the Luna team,

We develop CCS Sleep Studio (https://github.com/CCS-NIMHANS/CCS_SleepStudio), an open-source desktop application for sleep EEG scoring and analysis from the Centre for Consciousness Studies, NIMHANS, Bengaluru. It is MIT-licensed. We have included a native Rust re-implementation of Luna's POPS stager (`RUN-POPS lib=s2`), validated against Luna's output, together with the `s2` model files from `luna-base`, so that users can run POPS without installing Luna.

We understand that Luna is GPL-3.0 and that our port is therefore a derivative work. We currently ship it only as an optional component that is distributed under GPL-3.0 in a separate edition. We would like to ask:

1. Do you agree to this use? If you prefer we remove it, we will.
2. Are the `s2` model files covered by the same GPL-3.0 terms as `luna-base`, or do they have separate terms (for example data-use terms from the training cohorts)?
3. Would you be willing to grant permission to distribute the port and model files under the MIT licence, or with a linking exception, so that it can be included in all editions? If so, please state the copyright holder(s) and the wording you would like.
4. How would you like POPS and Luna to be cited? We cite Luna (software) and [POPS publication, to be confirmed].

We would be happy to share the port's source, our validation results and to contribute fixes back to Luna.

With thanks and best wishes,
[Name], on behalf of the CCS Sleep Studio authors
