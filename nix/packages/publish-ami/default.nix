{
  awscli2,
  coldsnap,
  writeNushellApplication,
}:

writeNushellApplication {
  name = "publish-ami";

  runtimeInputs = [
    awscli2
    coldsnap
  ];

  text = builtins.readFile ./publish-ami.nu;

  meta = {
    description = "Upload the disk images from build-ami as snapshots and register an AMI";
    longDescription = ''
      Takes the directory build-ami wrote, with root.img, data.img and metadata.json in it.
      Needs AWS credentials and AWS_REGION in the environment, but does not need root.
      It maps the root disk as /dev/xvda and the data disk as /dev/xvdh.
    '';
  };
}
