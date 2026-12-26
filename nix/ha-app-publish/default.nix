# nixbot effect for a version tag: pushes the images of the Home
# Assistant app to the registry that homeassistant/tincr/config.yaml
# names. The Supervisor pulls the tag that equals the app version.
{
  lib,
  mkEffect,
  skopeo,
  images,
  tag,
}:
assert lib.assertMsg (lib.all (
  image: tag == "v${image.imageTag}"
) images) "tag ${tag}, but homeassistant/tincr/config.yaml has a different version";
mkEffect {
  name = "ha-app-publish";
  secretsMap.git.type = "GitToken";
  inputs = [ skopeo ];
  effectScript = ''
    readSecretString git .token |
      skopeo login --username x-access-token --password-stdin ghcr.io
    ${lib.concatMapStrings (image: ''
      skopeo copy --policy ${skopeo.policy}/default-policy.json \
        docker-archive:${image} docker://${image.imageName}:${image.imageTag}
    '') images}
  '';
}
