(() => {
  const viewer = document.querySelector('model-viewer');
  const send = (message) => window.GodspeedViewer.postMessage(JSON.stringify(message));
  let lastReport = 0;
  let frame;
  const materials = new Map();

  function report(type) {
    send({type, time: viewer.currentTime || 0, duration: viewer.duration || 0,
      playing: !viewer.paused});
  }

  function scene() {
    // The pinned model-viewer bundle exposes Three.js through this symbol.
    const key = Object.getOwnPropertySymbols(viewer).find(key => key.description === 'scene');
    return viewer[key];
  }

  async function select(name) {
    viewer.pause();
    viewer.animationName = name;
    await viewer.updateComplete;
    if (viewer.animationName !== name) return;
    viewer.currentTime = 0;
    report('playback');
  }

  function tick(now) {
    if (viewer.paused) return;
    if (now - lastReport >= 100) {
      report('playback');
      lastReport = now;
    }
    frame = requestAnimationFrame(tick);
  }

  viewer.addEventListener('load', async () => {
    const model = scene()?.model;
    const clips = [...new Set(viewer.availableAnimations)];
    const {x, y, z} = viewer.getDimensions();
    let meshes = 0;
    let triangles = 0;
    model?.traverse(node => {
      if (!node.isMesh) return;
      meshes += 1;
      const count = node.geometry.index?.count ?? node.geometry.attributes.position?.count ?? 0;
      triangles += Math.floor(count / 3) * (node.isInstancedMesh ? node.count : 1);
    });
    if (clips.length) await select(clips[0]);
    send({type: 'loaded', clips, dimensions: [x, y, z], meshes, triangles,
      materials: viewer.model?.materials.length ?? 0, wireframe: !!model});
  });
  viewer.addEventListener('error', () => send({type: 'error'}));
  viewer.addEventListener('play', () => {
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(tick);
  });
  viewer.addEventListener('pause', () => {
    cancelAnimationFrame(frame);
    report('playback');
  });
  viewer.addEventListener('finished', () => report('playback'));

  window.godspeedViewer = {
    select,
    toggle() {
      if (viewer.paused) viewer.play();
      else viewer.pause();
      report('playback');
    },
    seek(seconds) {
      viewer.currentTime = Math.max(0, Math.min(seconds, viewer.duration));
      report('playback');
    },
    reset() {
      viewer.cameraOrbit = 'auto auto auto';
      viewer.cameraTarget = 'auto auto auto';
      viewer.fieldOfView = 'auto';
      viewer.jumpCameraToGoal();
    },
    lighting(exposure, shadow, studio) {
      viewer.exposure = exposure;
      viewer.shadowIntensity = shadow;
      viewer.environmentImage = studio ? 'legacy' : 'neutral';
    },
    wireframe(enabled) {
      const internal = scene();
      if (enabled) {
        internal?.model?.traverse(node => {
          if (!node.isMesh) return;
          for (const material of [node.material].flat()) {
            if (!material || materials.has(material)) continue;
            materials.set(material, material.wireframe);
            material.wireframe = true;
            material.needsUpdate = true;
          }
        });
      } else {
        for (const [material, original] of materials) {
          material.wireframe = original;
          material.needsUpdate = true;
        }
        materials.clear();
      }
      internal?.queueRender();
    }
  };
})();
