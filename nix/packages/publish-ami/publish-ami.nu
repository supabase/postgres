def write_output [name: string, value: string] {
    let output = ($env.GITHUB_OUTPUT? | default "")
    if ($output | is-not-empty) {
        $"($name)=($value)\n" | save --append $output
    }
}

# Upload the disk images from build-ami as snapshots and register an AMI.
# The directory is the one build-ami wrote, with root.img, data.img and metadata.json in it.
def main [build_directory: path] {
    let region = ($env.AWS_REGION? | default "")
    if ($region | is-empty) {
        error make { msg: "AWS_REGION is required but unset" }
    }

    let workdir = ($build_directory | path expand)
    let metadata_file = ($workdir | path join metadata.json)
    if not ($metadata_file | path exists) {
        error make { msg: $"no metadata.json in ($workdir), was it made by build-ami?" }
    }
    let root_image = ($workdir | path join root.img)
    let data_image = ($workdir | path join data.img)
    if not (($root_image | path exists) and ($data_image | path exists)) {
        error make { msg: $"root.img and data.img must be in ($workdir)" }
    }

    let metadata = (open $metadata_file)
    let ami_name = $metadata.ami_name
    let execution_id = $metadata.execution_id
    let root_size = $metadata.root_disk_size_gib
    let data_size = $metadata.data_disk_size_gib

    print "::group::Upload snapshots"
    # The images are sparse and trimmed, so coldsnap skips the empty blocks.
    # It tags each snapshot as it creates it, so the cleanup finds them even if registering the AMI fails.
    let upload = {|image: string, size: int, description: string|
        let snapshot = (coldsnap ...[
            --region $region
            upload
            $image
            --volume-size ($size | into string)
            --description $description
            --tag "Key=creator,Value=packer"
            --tag "Key=appType,Value=postgres"
            --tag $"Key=packerExecutionId,Value=($execution_id)"
            --omit-zero-blocks
            --no-progress
            --wait
        ] | str trim)
        if not ($snapshot =~ '^snap-[0-9a-f]+$') {
            error make { msg: $"unexpected snapshot ID from coldsnap for ($image): ($snapshot)" }
        }
        $snapshot
    }
    let root_snapshot = (do $upload $root_image $root_size $"($ami_name) root")
    let data_snapshot = (do $upload $data_image $data_size $"($ami_name) data")
    print "::endgroup::"

    print "::group::Register AMI"
    let volume = {|device: string, snapshot: string, size: int|
        {
            DeviceName: $device
            Ebs: {
                SnapshotId: $snapshot
                VolumeSize: $size
                VolumeType: gp3
                Iops: 3000
                Throughput: 125
                DeleteOnTermination: true
            }
        }
    }
    let block_devices = [
        (do $volume /dev/xvda $root_snapshot $root_size)
        (do $volume /dev/xvdh $data_snapshot $data_size)
    ]
    let tags = [{
        ResourceType: image
        Tags: [
            {Key: creator, Value: packer}
            {Key: appType, Value: postgres}
            {Key: postgresVersion, Value: $metadata.postgres_release_version}
            {Key: sourceSha, Value: $metadata.git_sha}
            {Key: packerExecutionId, Value: $execution_id}
        ]
    }]
    let ami_id = (aws ...[
        ec2
        register-image
        --name $ami_name
        --architecture $metadata.aws_arch
        --virtualization-type hvm
        --ena-support
        --root-device-name /dev/xvda
        --block-device-mappings ($block_devices | to json --raw)
        --tag-specifications ($tags | to json --raw)
        --output json
    ] | from json | get ImageId)
    aws ec2 wait image-available --image-ids $ami_id
    print "::endgroup::"

    print $"::notice title=AMI Published::AMI '($ami_name)' \(ID: ($ami_id)\) published in region ($region)"
    write_output stage2_ami_id $ami_id
}
