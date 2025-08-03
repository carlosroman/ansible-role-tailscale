-include .env

# Predefined molecule test command
MOLECULE_CMD ?= TS_AUTHKEY=${TS_AUTHKEY} molecule test

.PHONY : test
test :
	@(${MOLECULE_CMD})

.PHONY : test/ubuntu-2404
test/ubuntu-2404 :
	@(MOLECULE_DISTRO=ubuntu2404 ${MOLECULE_CMD})

.PHONY : test/ubuntu-2204
test/ubuntu-2204 :
	@(MOLECULE_DISTRO=ubuntu2204 ${MOLECULE_CMD})

.PHONY : test/debian-12
test/debian-12 :
	@(MOLECULE_DISTRO=debian12 ${MOLECULE_CMD})

.PHONY : test/debian-11
test/debian-11 :
	@(MOLECULE_DISTRO=debian11 ${MOLECULE_CMD})

.PHONY : test/rocky-9
test/rocky-9 :
	@(MOLECULE_DISTRO=rockylinux9 ${MOLECULE_CMD})

.PHONY : test/amazonlinux-2023
test/amazonlinux-2023 :
	@(MOLECULE_DISTRO=amazonlinux2023 ${MOLECULE_CMD})

.PHONY : test/all
test/all : test/ubuntu-2404
test/all : test/ubuntu-2204
test/all : test/debian-12
test/all : test/debian-11
test/all : test/rocky-9
test/all : test/amazonlinux-2023

.PHONY : test/ubuntu
test/ubuntu : test/ubuntu-2404
test/ubuntu : test/ubuntu-2204

.PHONY : test/debian
test/debian : test/debian-12
test/debian : test/debian-11

.PHONY : lint
lint :
	@(yamllint .)
