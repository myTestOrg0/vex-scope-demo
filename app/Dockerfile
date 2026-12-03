# Stands in for a team image built on a hardened base: the base layer plus one layer of our own.
# Public debian:13 is used because the test organization has no dhi.io credentials;
# Trivy matches VEX on package PURLs and on the image name, and both are reproduced here.
FROM debian:13@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2
RUN echo "team application layer" > /app.txt
