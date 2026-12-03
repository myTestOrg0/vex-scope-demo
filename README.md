# TEST: DHI VEX inheritance

Checks whether Docker Hardened Images "not affected" VEX statements apply to an image built on top of a
hardened base, with the Trivy version and flags of `lidofinance/actions` `k8s-build-push-harbor.yml`.

`control/` holds two statements copied from the DHI `debian-base` document. Only the image product id is
changed, to the form Trivy builds for an image: one is keyed to the team image, one to the base image.
